# xlsx-sum

A proof of concept: how fast can we go from a problem statement to an app running in a fresh AWS
environment, deployed by a pipeline from a GitHub PR? See [BRIEF.md](BRIEF.md) for the full brief.

The app is deliberately trivial: sign in, upload an `.xlsx` file, pick a column, get its sum.

To start a new project from this template, see [NEW-PROJECT.md](NEW-PROJECT.md).

[sum-history](https://github.com/lunky/sum-history) is the second experiment, built from this template. It adds a
database (PostgreSQL on RDS), migrations as their own deploy step, and a tested rollback, restore and password
rotation. Copy from it for an app that needs a database.

## Results

How fast can we get from a problem statement to an app in a fresh AWS environment, deployed by a pipeline?
**Under three hours**, on 2026-12-12. Times count from creating the empty GitHub repo and come from git, GitHub
and AWS records:

| Milestone | Elapsed |
|---|---|
| App working locally, with tests | 0h 46m |
| New AWS account created | 1h 04m |
| State bucket, ECR and pipeline roles in place | 1h 45m |
| App live over HTTPS, deployed by hand | 2h 30m |
| First deploy by the pipeline finished | 2h 48m |

That is wall-clock time, including reviews, approvals and setting up the AWS account and sign-in. From then on:

- Pull request checks and plan: about 1 minute.
- Merge to the new version starting up: about 2 minutes. The whole deploy run takes about 4.

## Run locally

Needs the .NET 11 SDK.

```bash
dotnet test
dotnet run --project src/XlsxSum                       # http://localhost:5143
```

Sign in with `demo` / `throwaway`. That login is in `appsettings.Development.json`, so it only works in
Development. Anywhere else the app refuses to start until it is given its own credentials.

To reach the app from another machine, listen on all interfaces:

```bash
dotnet run --project src/XlsxSum -- --urls http://0.0.0.0:5143
```

## Run in a container

There is no Dockerfile; the .NET SDK builds the image. The container needs its own username and password hash:

```bash
dotnet run --project src/XlsxSum -- hash-password      # prompts, then prints a hash
dotnet publish src/XlsxSum /t:PublishContainer
docker run --rm -p 8080:8080 -e Auth__Username='<username>' -e Auth__PasswordHash='<hash>' xlsx-sum
```

Then open http://localhost:8080.

## What gets summed

Numeric cells in the chosen column of the **first** worksheet. Text (including numbers stored as
text), dates, booleans, errors and blanks are skipped. Formula cells use the result saved in the
file, so a formula that was never calculated by Excel is skipped too.

## AWS setup (once, by hand)

The project has its own AWS account, `xlsx-sum-dev`, so its permissions, costs and resources are separate
from everything else. You sign in through IAM Identity Center:

```bash
aws sso login --profile xlsx-sum-dev                   # add --use-device-code on a remote machine
```

`infra/bootstrap` creates what the pipeline needs before it can run: the Terraform state bucket, the ECR
repository, GitHub's OIDC provider, the pipeline's plan and apply roles, a DNS zone for the app's name, and a
monthly budget with email alerts.

The app's name is a subdomain of a domain in another AWS account. Bootstrap adds one NS record there, using
a second CLI profile (`default` unless you set `parent_dns_profile`). Nothing else in that account is touched.

```bash
cd infra/bootstrap
cp terraform.tfvars.example terraform.tfvars           # then fill in the values
terraform init
terraform apply
```

Its state is a **local file**, `infra/bootstrap/terraform.tfstate`, which git ignores. Keep it: without it,
Terraform no longer knows about these resources and they would have to be imported or deleted by hand.

AWS emails a link to `alert_email`. **Click it**, or the site-down alarm reaches nobody.

Then create the app's credentials. They are kept out of Terraform and its state:

```bash
export AWS_PROFILE=xlsx-sum-dev
dotnet run --project src/XlsxSum -- hash-password      # prompts, then prints a hash
aws ssm put-parameter --region ca-central-1 --name /xlsx-sum/dev/auth/username      --type SecureString --value '<username>'
aws ssm put-parameter --region ca-central-1 --name /xlsx-sum/dev/auth/password-hash --type SecureString --value '<hash>'
```

## Pipelines

- **Pull request** (`.github/workflows/pr.yml`): builds, lints, tests, checks the Terraform, then posts the
  `terraform plan` for `infra/app` as a comment. Pull requests from forks stop before the plan, because they
  get no AWS access.
- **Merge to `main`** (`.github/workflows/deploy.yml`): tests, pushes an image tagged with the commit SHA, runs
  `terraform apply`, then checks that the new version is the one running. It can also be run by hand from the
  Actions tab, on `main` only, for example to bring back a paused site.

Both sign in to AWS through OIDC, so no AWS keys are stored in GitHub. `infra/bootstrap` is never run by the
pipeline. The workflows read these repository **variables**. None are secret, but in a public repo they show up
in workflow logs:

| Variable | Value |
|---|---|
| `AWS_ACCOUNT_ID` | The account ID |
| `AWS_REGION` | `ca-central-1` |
| `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `ECR_REPOSITORY_URL` | Outputs of `infra/bootstrap` |
| `TF_STATE_BUCKET` | The `state_bucket` output of `infra/bootstrap` |
| `DOMAIN_NAME` | The app's address, without `https://` |

## Going back to an earlier version

If a release is wrong but running, undo it the same way it arrived:

1. On GitHub, open the merged pull request and click **Revert**. That opens a new pull request.
2. Wait for its checks, then merge it. The pipeline deploys the previous code as a new version.

Tested in [sum-history](https://github.com/lunky/sum-history): about 8 minutes from clicking Revert to the fix being
live. A version that **can't start** needs no action to keep the site up: ECS rolls back by itself and the pipeline
fails. Revert it anyway, or the next merge deploys it again.

A revert doesn't undo database changes, so with a database, migrations may only add things.

## Deploy by hand

`infra/app` creates the network, load balancer, certificate and ECS service. The pipeline normally runs this;
by hand it is:

```bash
export AWS_PROFILE=xlsx-sum-dev
SHA=$(git rev-parse HEAD)                              # commit first, so the tag matches the code
REPO=$(terraform -chdir=infra/bootstrap output -raw ecr_repository_url)
BUCKET=$(terraform -chdir=infra/bootstrap output -raw state_bucket)

dotnet publish src/XlsxSum /t:PublishContainer -p:ContainerImageTag=$SHA
aws ecr get-login-password --region ca-central-1 | docker login --username AWS --password-stdin ${REPO%%/*}
docker tag xlsx-sum:$SHA $REPO:$SHA
docker push $REPO:$SHA

cd infra/app
cp terraform.tfvars.example terraform.tfvars           # first time only, then fill in the values
terraform init -backend-config="bucket=$BUCKET"
terraform apply -var image_tag=$SHA
```

## Teardown

1. `terraform destroy -var image_tag=none` in `infra/app`. Do this first: the load balancer costs money while it exists.
2. Empty the ECR repository and the state bucket, including old object versions, then `terraform destroy` in `infra/bootstrap`.
3. Delete the two SSM parameters.
4. Optionally, close the `xlsx-sum-dev` account from the AWS Organizations console.

## Not done / would do next

- **Redirecting HTTP to HTTPS.** Port 80 is closed, so an `http://` address fails instead of redirecting.
- **Encryption between the load balancer and the app.** HTTPS ends at the load balancer; the last hop is plain HTTP inside the VPC.
- **Database, migrations, multiple users** and user management.
- **Login rate limiting** or lockout.
- **Persisted Data Protection keys.** They live in the container, so every deploy or restart signs users out. Running more than one task would also need them shared.
- **Limits on decompressed workbook size.** Uploads are capped at 10 MB, but a hostile file could expand to much more in memory.
- **More environments**, and per-PR preview environments.
- **Private subnets and NAT**, autoscaling, multiple tasks, and a WAF.
- **Monitoring and alerting** beyond CloudWatch logs, a budget alert and one alarm. The alarm watches for healthy tasks
  behind the load balancer, so it can't see DNS or certificate problems. Neither alert has been applied yet: this
  site was paused when they were added, so `infra/bootstrap` must be applied before the next deploy.
- **Tighter least-privilege IAM** for the pipeline roles. Comments in `infra/bootstrap` mark where they are broader than production should be.
