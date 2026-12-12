# BRIEF — xlsx-sum POC

## Goal

A proof of concept that answers one question: **how fast can we go from a problem statement to an app running in a freshly stood-up AWS environment, deployed by a CI/CD pipeline from a GitHub PR?**

The app itself is deliberately trivial. The pipeline and the environment are the point.

**The app:** a password-protected web page where a signed-in user uploads an `.xlsx` file, picks a column, and gets back the sum of the numbers in that column.

**The pipeline:** a PR runs build, tests and `terraform plan`. Merging to `main` builds and pushes a container image, then deploys it to a single `dev` environment with `terraform apply`.

This is a POC. Where we take a shortcut a real system wouldn't, call it out in a comment or in the README's "Not done / would do next" section rather than building it.

## How to work (for Claude Code)

- Work **one slice at a time**, in the order below. Start each slice in plan mode and wait for my OK on the plan.
- At the end of each slice, stop. Tell me how to verify it, and propose a commit message. Don't start the next slice until I say so.
- **Always ask before** `terraform apply`, `terraform destroy`, or anything that creates or changes IAM. Everything else (editing files, `dotnet` commands, `terraform fmt/validate/plan`, `docker build`) can go ahead.
- Never write secrets into files, Terraform variables or Terraform state. Secrets live in SSM Parameter Store and are created by hand (see slice 2).
- Prefer boring, well-documented choices over clever ones.

## Decisions (already made — don't re-litigate)

| Area | Decision |
|---|---|
| Runtime | .NET 11, ASP.NET Core minimal API |
| Excel parsing | ClosedXML |
| Auth | ASP.NET Core **cookie authentication**, single user, **no database**. Username and a password hash (made with `PasswordHasher<T>` from `Microsoft.Extensions.Identity.Core`) are read from configuration. In AWS they come from SSM Parameter Store `SecureString`s injected into the ECS task as secrets. |
| Container | `dotnet publish /t:PublishContainer` — no Dockerfile |
| Registry | ECR, images tagged with the git commit SHA |
| Hosting | ECS on **Fargate**, `desired_count = 1`, behind an **ALB**. HTTPS on 443 only, ending at the ALB; plain HTTP on 8080 from the ALB to the task |
| Domain | Own Route 53 zone for the app's name in the project account, delegated by one NS record from the owner's existing domain. ACM certificate. The name is passed in as a variable |
| Network | New VPC, 2 AZs, **public subnets only**, tasks get public IPs; task security group only accepts traffic from the ALB's security group. No NAT gateway. |
| IaC | Terraform. Remote state in S3 with S3 native locking (`use_lockfile = true`) — no DynamoDB |
| AWS account | A dedicated account, `xlsx-sum-dev`, in the owner's AWS Organization. Sign-in through IAM Identity Center with the CLI profile `xlsx-sum-dev` |
| Region | `ca-central-1` |
| CI/CD | GitHub Actions, authenticating to AWS via **OIDC** (no stored AWS keys) |
| Deploy mechanism | Pipeline runs `terraform apply -var image_tag=<sha>` — one path for infrastructure and releases |
| Pipeline roles | Two IAM roles: **plan** (read-only + state access, trusted for `pull_request`) and **apply** (deploy permissions, trusted only for `main`) |
| Health check | `GET /health`, anonymous, returns 200 |
| Environments | One: `dev` |

## Repo layout (target)

```
/
├── BRIEF.md
├── README.md
├── src/XlsxSum/                 # ASP.NET Core app
├── tests/XlsxSum.Tests/         # xUnit tests
├── infra/
│   ├── bootstrap/               # applied once, by hand, from a dev machine
│   └── app/                     # applied by the pipeline
└── .github/workflows/
    ├── pr.yml
    └── deploy.yml
```

## Slices

### Slice 1 — App runs locally

- Endpoints:
  - `GET /health` — anonymous, 200.
  - `GET /login`, `POST /login`, `POST /logout` — simple HTML login form, cookie auth.
  - `GET /` — requires auth; HTML page with the upload form (file + column letter, default `A`).
  - `POST /sum` — requires auth; accepts the upload, sums numeric cells in the chosen column of the first worksheet (non-numeric cells, including a header row, are skipped), and shows the total and how many cells were counted.
- Upload form uses ASP.NET Core **antiforgery** (minimal API form binding requires it).
- Reject non-`.xlsx` files and anything over **10 MB** with a clear message.
- A small way to produce a password hash locally, e.g. `dotnet run --project src/XlsxSum -- hash-password`, which prompts for a password and prints the hash. Don't log or echo the password.
- Local dev credentials are a throwaway login (`demo` / `throwaway`) in `appsettings.Development.json`, which only loads in Development. Real credentials never go in appsettings.
- Tests: the summing logic (numbers, blanks, text, header row, different column) using a workbook generated in the test; plus one integration test that `/health` returns 200 and `/` redirects to login when signed out.
- **Done when:** `dotnet test` passes; running locally I can log in, upload a sheet and see the right total; `dotnet publish /t:PublishContainer` builds an image that runs under `docker run` with credentials passed as env vars.

### Slice 2 — Bootstrap (applied once, by hand)

`infra/bootstrap/` uses **local state** (it creates the state bucket, so it can't live in it). It creates:

- **S3 state bucket** — versioning on, encryption on, all public access blocked.
- **ECR repository** for the app (here, not in `infra/app`, so the first image can be pushed before the ECS service exists). Lifecycle rule keeping the last ~10 images.
- **GitHub OIDC provider** (`token.actions.githubusercontent.com`).
- **Plan role** — trust: `repo:lunky@1747884/poc@1494070049:pull_request`. Permissions: AWS-managed `ReadOnlyAccess`, plus read on the state bucket and write/delete on the `*.tflock` lock object. Denied `ssm:GetParameter*`, so pull requests can't read the app's credentials.
- **Apply role** — trust: `repo:lunky@1747884/poc@1494070049:ref:refs/heads/main`. Permissions: what `infra/app` needs (EC2/VPC, ELB, ECS, ECR push, CloudWatch Logs, IAM for the task roles incl. `iam:PassRole`), plus state bucket read/write. No SSM read: Terraform refers to the parameters by ARN and never reads their values. Also ACM, and DNS records in the app's own zone. Broad-but-scoped is acceptable for a POC; note where it's broader than production would be.
- **DNS zone** for the app's name, plus the NS record delegating it from the parent domain (a second provider, used only for that record).
- Outputs: state bucket name, ECR repository URL, plan role ARN, apply role ARN.

Note: the repo uses GitHub's immutable OIDC subject format (default for repos created since July 15, 2026), so `sub` includes the numeric owner and repo IDs. Check with `gh api repos/lunky/poc/actions/oidc/customization/sub`.

Gotcha to respect: if a workflow job uses a GitHub `environment:`, the OIDC `sub` claim becomes `repo:lunky@1747884/poc@1494070049:environment:<name>` instead of the branch form. Either don't use environments, or make the apply role's trust match.

**Manual steps** (list them in the README; I run them, not Terraform):

```bash
export AWS_PROFILE=xlsx-sum-dev
aws ssm put-parameter --region ca-central-1 --name /xlsx-sum/dev/auth/username      --type SecureString --value '<username>'
aws ssm put-parameter --region ca-central-1 --name /xlsx-sum/dev/auth/password-hash --type SecureString --value '<hash from slice 1>'
```

- **Done when:** `terraform apply` in `infra/bootstrap` succeeds and the outputs are printed; the two SSM parameters exist.

### Slice 3 — App infrastructure, proven by hand

`infra/app/` uses the S3 backend from slice 2. It creates:

- VPC, 2 public subnets across 2 AZs, internet gateway, route table.
- ACM certificate (DNS-validated) and an alias record for the app's name.
- ALB + HTTPS listener on port 443 + target group (`ip` target type, health check `/health`).
- Security groups: ALB open on 443 to the internet; tasks accept the app port only from the ALB SG.
- ECS cluster, task definition (image = `<ecr_url>:<var.image_tag>`, secrets from the two SSM parameters, logs to a CloudWatch log group with short retention), Fargate service with `desired_count = 1`, public IP assigned.
- Task execution role with permission to pull from ECR, write logs, and read those two SSM parameters (and decrypt them).
- Outputs: site URL, ALB DNS name.

For this slice I push one image by hand (`docker push` to ECR, tagged with the current commit SHA) and run `terraform apply -var image_tag=<sha>` myself.

- **Done when:** the site URL shows the login page, I can log in, upload a sheet and get the right total.

### Slice 4 — Pipelines

Repo **variables** (not secrets — none of these are secret): `AWS_REGION`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `ECR_REPOSITORY_URL`, `TF_STATE_BUCKET` if needed.

`pr.yml` — on `pull_request` to `main`:
1. `dotnet build` + `dotnet test`.
2. `terraform fmt -check` and `terraform validate` for `infra/app`.
3. Assume the **plan** role via OIDC; `terraform plan -var image_tag=${{ github.sha }}` for `infra/app`.
4. Nice to have: post the plan summary as a PR comment.

`deploy.yml` — on `push` to `main`:
1. `dotnet test`.
2. Assume the **apply** role via OIDC.
3. Build the image with `PublishContainer`, tag with the commit SHA, push to ECR.
4. `terraform apply -auto-approve -var image_tag=${{ github.sha }}` for `infra/app`.
5. `aws ecs wait services-stable`, then smoke-test `GET https://<domain>/health`.
6. Use a `concurrency` group so two deploys never run at once.

Workflows need `permissions: id-token: write, contents: read` (plus `pull-requests: write` if commenting on PRs).

- **Done when:** both workflows are committed and pass on their first real run.

### Slice 5 — End-to-end proof

Make a small visible change (e.g. page heading), open a PR, see build/test/plan pass, merge, watch the deploy, and see the change at the site URL.

- **Done when:** that change is live, deployed only by the pipeline.

## Out of scope (mention in README, don't build)

Database and migrations · multi-user / user management · more than one environment · per-PR preview environments · private subnets and NAT · autoscaling and multiple tasks (with more than one task, ASP.NET Data Protection keys would need to be shared, or users get logged out) · WAF · monitoring and alerting beyond CloudWatch logs · tighter least-privilege IAM.

## Teardown (README)

1. `terraform destroy` in `infra/app` (the ALB costs money while it exists).
2. Empty the ECR repository and the state bucket (including object versions), then `terraform destroy` in `infra/bootstrap`.
3. Delete the two SSM parameters.
4. Optionally, close the `xlsx-sum-dev` AWS account.
