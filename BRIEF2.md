# BRIEF — sum-history POC (experiment 2)

This is a handoff. The work happens in a **new repo and a new Claude Code session** that has none of the history of experiment 1. Everything that session needs is here or in the files this document points to.

## Goal

Experiment 1 (`xlsx-sum`) answered: how fast can we go from a problem statement to an app in a fresh AWS environment, deployed by a pipeline from a GitHub PR? Answer: **2h 48m**, of which roughly 35 minutes was build work and 2h 05m was waiting on the owner (plans, questions, approvals, AWS console).

Experiment 2 asks: **how much faster is it the second time, when the app is more realistic: a database, real user accounts with roles, an API and a Blazor WebAssembly frontend?**

It also tests something experiment 1 never did: **the pipeline creating the app's whole infrastructure from nothing**. Last time that was first done by hand.

**The app:** signed-in users upload an `.xlsx` file, pick a column and get its sum, as before. Now each result is saved, users see their own history, and admins see everyone's and manage users.

This is a POC. Where we take a shortcut a real system wouldn't, say so in a comment or in the README's "Not done / would do next" section rather than building it.

## How to work (for Claude Code)

- Work **one slice at a time**, in order. Start each slice in plan mode and wait for my OK on the plan. Don't ask whether to write a plan, just write it.
- At the end of each slice, stop. Tell me how to verify it and propose a commit message. Don't start building the next slice until I approve its plan.
- **Always ask before** `terraform apply`, `terraform destroy`, or anything that creates or changes IAM. Once slice 3 is approved, the pipeline's own applies on merge to `main` are covered by my merging the PR. Everything else (editing files, `dotnet`, `docker`, `terraform fmt/validate/plan`) can go ahead.
- Never write secrets into files, Terraform variables or Terraform state. The throwaway local login and local database password below are the only exceptions.
- **No account IDs, real domain names or email addresses in committed files.** Pass them in as variables; `*.tfvars` stays git-ignored.
- Prefer boring, well-documented choices over clever ones.
- When work is done, verify it yourself in a real browser, not only with tests and curl. Experiment 1 had a bug that only a browser showed.
- When I ask you to run the app, listen on `0.0.0.0`.
- If you're waiting on me for more than a minute, send a notification. More is better than fewer.
- **Record the time** at each milestone in "Results", below. The timing is the point of the experiment.

## Where things stand

### Already done (don't redo)

| What | Detail |
|---|---|
| AWS Organization | Exists. The owner's original AWS account is the management account |
| IAM Identity Center | Enabled in `ca-central-1`, with the owner's user and an `AdministratorAccess` permission set |
| Parent domain | Hosted in Route 53 in the management account, reachable with the CLI profile `default` |
| CLI sign-in | `~/.aws/config` has `[sso-session xlsx-sum]`. It belongs to the whole Organization, despite its name, so reuse it |
| Working example | Experiment 1's Terraform and workflows, at `github.com/lunky/poc`, cloned to `~/devel/poc`. Deployed and proven |

Experiment 1's site is paused, but its account, DNS zone, state and roles still exist. **Don't change anything in the `xlsx-sum-dev` account, and don't enable the `poc` repo's Deploy workflow**: it is disabled on purpose, because it would bring the paused site back. Apart from slice 0 and slice 5's write-back, treat `~/devel/poc` as read and copy only.

### Needs doing: set up the new machine

Experiment 1's machine has been destroyed, so nothing on it can be relied on.

1. Install the .NET SDK 11.0.1xx, Terraform 1.17.3, Docker, the AWS CLI, `gh` and Claude Code. Sign in to `gh` as `lunky` and set up an SSH key for GitHub.
2. Clone this repo: `git clone -b experiment-2 git@github.com:lunky/poc.git ~/devel/poc`
3. Unpack the owner's private bundle, `poc-private.tgz`, into the home directory: `tar xzf poc-private.tgz -C ~`. It holds what can't be in a public repo: experiment 1's bootstrap state, both `terraform.tfvars` files, `~/.aws/config` and the earlier Claude conversations. It overwrites files of the same name, so do this before configuring the AWS CLI.
4. Sign in to AWS again. The bundle contains no credentials.

### Needs doing: owner's setup

Steps 1 to 3 can be done before the session starts.

1. **New AWS account.** In the management account: AWS Organizations → Add an AWS account → name `sum-history-dev`. It needs an email address no other AWS account uses; a plus-address usually works.
2. **Give yourself access.** IAM Identity Center → AWS accounts → `sum-history-dev` → Assign users → your user → `AdministratorAccess`.
3. **CLI profile.** Add this to `~/.aws/config`, then sign in:

   ```ini
   [profile sum-history-dev]
   sso_session = xlsx-sum
   sso_account_id = <new account ID>
   sso_role_name = AdministratorAccess
   region = ca-central-1
   output = json
   ```

   ```bash
   aws sso login --profile sum-history-dev --use-device-code
   aws sts get-caller-identity --profile sum-history-dev    # must show the NEW account ID
   ```

4. **Empty GitHub repo.** The clock starts here. Public, like the first one, so Actions minutes are free:

   ```bash
   gh repo create lunky/sum-history --public
   mkdir ~/devel/sum-history && cd ~/devel/sum-history
   git init -b main && git remote add origin git@github.com:lunky/sum-history.git
   cp ~/devel/poc/BRIEF2.md BRIEF.md
   cp ~/devel/poc/REQUIREMENTS.md .
   ```

5. **During slice 2:** create two SSM parameters (commands are in that slice).
6. **Throughout:** approve plans, the bootstrap apply, and merge the PRs.

### Private values the session will need

Kept out of this file because the repo is public. Ask the owner, or read them locally:

| Value | Where |
|---|---|
| New account ID | `~/.aws/config`, after step 3 |
| Parent domain, and the account ID that holds it | `~/devel/poc/infra/bootstrap/terraform.tfvars`, from the private bundle (`parent_domain`, `parent_dns_account_id`). Ignore the other values there; they belong to experiment 1 |
| App address | `sum-history.<parent domain>` |

## Decisions (already made — don't re-litigate)

| Area | Decision |
|---|---|
| Name | `sum-history`, used for the repo, account, AWS resources and subdomain |
| Runtime | .NET 11 |
| Template | The one built into the SDK: `dotnet new blazor -int WebAssembly -ai -au Individual`. Microsoft-maintained and the closest fit. No React or Angular |
| Shape | Three projects: an ASP.NET Core **server** (API, sign-in pages, hosts the client), a **Blazor WebAssembly client**, and a small **contracts** library of request and response types that both use. One container, one origin, so no CORS and no tokens in the browser |
| API | **FastEndpoints** 9 under `/api`, one class per endpoint, with its built-in FluentValidation support for validating requests. `GET /health` can stay a one-line `MapGet`. Authorization is enforced **in the API**; hiding things in the UI is only convenience |
| API client | **Refit** 18 (`Refit.HttpClientFactory`): the client calls the API through typed interfaces, never `HttpClient` directly |
| Auth | **ASP.NET Core Identity** with its cookie, stored in the database. The template's sign-in pages are server-rendered; keep them |
| Roles | `Admin` and `User`, in Identity's own role tables |
| New users | **No public sign-up**, because the site is on the internet. An admin creates users. The first admin is created at startup from configuration if it doesn't exist |
| Email | None. No confirmation emails and no self-service reset; an admin sets a new password |
| Database | PostgreSQL 18. **RDS** in AWS, the `postgres:18` container locally |
| Data access | EF Core 11 with `Npgsql.EntityFrameworkCore.PostgreSQL` 11 |
| Migrations | EF Core migrations, applied **at app startup** for the timed slices. POC shortcut, safe here because only one task runs. Slice 5 moves them to their own step |
| Database password | `manage_master_user_password = true`: RDS creates and rotates it in **Secrets Manager**, so it never reaches Terraform state. The app reads it at runtime (see "Known traps") |
| Data Protection keys | Stored in the database, so deploys no longer sign everyone out |
| Excel parsing | ClosedXML. Copy `ColumnSummer.cs` and its tests from experiment 1 |
| Container | `dotnet publish /t:PublishContainer`, no Dockerfile. ECR, tagged with the commit SHA |
| Hosting | ECS Fargate, one task, 0.25 vCPU / 1 GB, behind an ALB. HTTPS on 443 only; HTTP on 8080 from the ALB to the task |
| Network | New VPC. 2 public subnets for the ALB and task, plus **2 private subnets for RDS** with no internet route. No NAT gateway |
| RDS | `db.t4g.micro`, single-AZ, 20 GB gp3, encrypted, not publicly accessible, port 5432 from the app's security group only |
| RDS lifecycle | Lives in `infra/app`. `skip_final_snapshot = true` and no deletion protection, so **pausing the site deletes the data**. Fine for a demo; say so in the README |
| IaC | Terraform, AWS provider `~> 6.0`, S3 state with `use_lockfile` |
| AWS account | New account `sum-history-dev`, region `ca-central-1` |
| CI/CD | GitHub Actions with OIDC, actions pinned to commit SHAs, deploy by `terraform apply -var image_tag=<sha>` |
| Environments | One: `dev` |

A new account, rather than reusing `xlsx-sum-dev`, keeps projects separate as we would for clients. It also lets bootstrap be reused almost as is: an AWS account can only have one GitHub OIDC provider, so a second bootstrap in the old account would fail.

## Data model

- **Identity's tables**, created by its migration: `AspNetUsers`, `AspNetRoles`, `AspNetUserRoles`, `AspNetUserClaims`, `AspNetRoleClaims`, `AspNetUserLogins`, `AspNetUserTokens`, `AspNetUserPasskeys`.
- **`SumResults`**: id, user id (foreign key to `AspNetUsers`), file name, column, total, cells counted, created at (UTC). The uploaded file itself is **not** stored.
- **`DataProtectionKeys`**: from `Microsoft.AspNetCore.DataProtection.EntityFrameworkCore`.

## API

| Endpoint | Who | Does |
|---|---|---|
| `GET /health` | Anyone | 200. Doesn't query the database |
| `POST /api/sums` | Signed in | Upload a file and column; sums, saves and returns the result |
| `GET /api/sums` | Signed in | My results, newest first |
| `DELETE /api/sums/{id}` | Owner or admin | Deletes one. Someone else's id returns 404 |
| `GET /api/admin/sums` | Admin | Everyone's results, with user |
| `GET /api/admin/users` | Admin | Users and their roles |
| `POST /api/admin/users` | Admin | Create a user with a password and role |
| `PUT /api/admin/users/{id}/role` | Admin | Change role. Refuses to remove the last admin |
| `POST /api/admin/users/{id}/password` | Admin | Set a new password |

Not signed in returns **401** and wrong role returns **403**, never a redirect to a login page. Uploads: `.xlsx` only, 10 MB maximum, with a clear message.

## Repo layout (target)

```
/
├── BRIEF.md
├── README.md
├── compose.yaml                     # local PostgreSQL
├── src/SumHistory/                  # server: FastEndpoints, Identity, EF Core, migrations
├── src/SumHistory.Client/           # Blazor WebAssembly, Refit interfaces
├── src/SumHistory.Contracts/        # request and response types, no other dependencies
├── tests/SumHistory.Tests/
├── infra/bootstrap/                 # applied once, by hand
├── infra/app/                       # applied only by the pipeline
└── .github/workflows/{pr,deploy}.yml
```

## Slices

### Slice 0 — Fix the template first (in the `poc` repo, before the clock starts)

Close the cheap gaps in [REQUIREMENTS.md](REQUIREMENTS.md), so this app inherits the fixes. Work on the `experiment-2` branch.

- C# linting and format checks in `pr.yml` (A3).
- Dependabot for NuGet, GitHub Actions and Terraform (A4).
- Terraform for a budget alert and a "site is down" alarm that emails the owner (E2, E3). The email address is a variable, never committed. The pipeline roles will need matching permissions.
- Branch protection on `main` that requires the PR checks (A2). It's a GitHub setting, so ask before changing it, and repeat it for the new repo.

Write and validate the Terraform here, but don't apply it: it gets its real test in the new account.

- **Done when:** the PR checks pass with the new linting, and `terraform validate` passes for both configurations.

### Slice 1 — App runs locally

- Generate from the template, then switch it from SQLite to PostgreSQL and add roles, the API, the pages and first-admin creation.
- Client pages: upload and my history; admin: all results; admin: users.
- Copy `.gitignore` and `global.json` from experiment 1. The `.gitignore` already covers Terraform state and `*.tfvars`.
- Local login `demo@example.com` / `throwaway`, as an admin, in `appsettings.Development.json` only. Set the password rule to at least 8 characters with no required character types, so this is valid.
- Outside Development, the app refuses to start if its database settings are missing, or if there is no admin yet and no first-admin settings.
- Turn on account lockout for failed sign-ins.
- Tests: the copied summing tests, plus API tests against a real PostgreSQL using Testcontainers: 401 signed out, 403 for a `User` on admin endpoints, users can't see or delete each other's results, the last admin can't be removed, `/health` works. Call the API through the client's own Refit interfaces where practical, so a route or type that doesn't match fails a test.
- **Done when:** `dotnet test` passes; in a browser I can sign in, upload, see the result still there after restarting the app, and create a `User` who can't reach the admin pages or API; the published container runs against the local database.

### Slice 2 — Bootstrap (applied once, by hand)

Copy `infra/bootstrap` from experiment 1, including `.terraform.lock.hcl`, but **not** its `terraform.tfstate*`, `terraform.tfvars` or `.terraform/`. It creates the state bucket, ECR repository, GitHub OIDC provider, plan and apply roles, and DNS zone with its NS record in the parent domain. State is a local file; tell me to back it up.

Change:

- Defaults: `project` to `sum-history` and `aws_profile` to `sum-history-dev`.
- `github_subject_prefix`: look up the new repo's value with `gh api repos/lunky/sum-history/actions/oidc/customization/sub`. It contains numeric IDs, so experiment 1's won't work.
- **Apply role**, new permissions:
  - RDS instances and subnet groups, limited to the region. Include tagging and describe actions.
  - `secretsmanager:CreateSecret`, `secretsmanager:TagResource` and `kms:DescribeKey`, which RDS needs from whoever creates a database with a managed password.
  - `rds.amazonaws.com` added to the allowed service-linked roles.
  - No `secretsmanager:GetSecretValue`.
- **Plan role:** add `secretsmanager:GetSecretValue` and `secretsmanager:BatchGetSecretValue` to the existing Deny, so pull requests can't read the database password.

Check the role policies against the AWS docs and the IAM policy simulator before asking me to apply. Any permission missed here surfaces as a failed pipeline run in slice 3.

**Manual steps** (I run these). The leading space keeps the password out of shell history in most bash setups:

```bash
export AWS_PROFILE=sum-history-dev
 aws ssm put-parameter --region ca-central-1 --name /sum-history/dev/admin/email    --type SecureString --value '<email>'
 aws ssm put-parameter --region ca-central-1 --name /sum-history/dev/admin/password --type SecureString --value '<password>'
```

Set the repo **variables** from the bootstrap outputs: `AWS_ACCOUNT_ID`, `AWS_REGION`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `ECR_REPOSITORY_URL`, `TF_STATE_BUCKET`, `DOMAIN_NAME`.

- **Done when:** bootstrap is applied, a follow-up plan shows no changes, the new zone resolves publicly, both parameters exist and the repo variables are set.

### Slice 3 — Infrastructure and pipelines, created by the pipeline

Copy `infra/app` and `.github/workflows` from experiment 1 (again without state, tfvars or `.terraform/`) and change:

- `infra/app`: new name and profile comments; RDS with its subnet group, private subnets and security group; an outbound 5432 rule from the app to the database; a **task role** that can read only the database secret; environment variables for the database host, name, user and secret ARN; the two admin parameters as ECS secrets, replacing the old username and password hash; `health_check_grace_period_seconds` of about 120, because migrations run at startup.
- `pr.yml`: no new AWS access. GitHub's Ubuntu runners have Docker, so the Testcontainers tests should run as they are.
- `deploy.yml`: new project path and image name. Also add `workflow_dispatch`, limited to `main`, so the site can be brought back without a commit.

Open a PR. Its plan should show everything "to add". When I merge it, the pipeline creates it all. **Don't create `infra/app` by hand first**, even if the first run fails: fix the cause and let the pipeline retry. Role changes still go through bootstrap, with my approval. Expect the first deploy to be slow, as RDS alone can take 10 minutes or so.

- **Done when:** the site is live, created entirely by the pipeline, and I can sign in as the admin and do everything from slice 1. Also confirm that the database isn't reachable from the internet and that the state file contains no password.

### Slice 4 — End-to-end proof

Make a small change that **includes a database migration**: an optional `Note` on each result, entered at upload and shown in the history. Open a PR, see the checks pass, merge and watch it deploy.

- **Done when:** the change is live, deployed only by the pipeline; results saved before the deploy are still there; and I'm **still signed in** afterwards.

Then fill in "Results". The timed part ends here.

### Slice 5 — Break it

Not timed, so the comparison with experiment 1 stays fair. It tests the requirements that a successful deploy never exercises. Ask before each step that causes an outage or changes data.

| Test | Expected | Requirement |
|---|---|---|
| Deploy a version that won't start | ECS rolls back and the pipeline **fails** | B5, B6 |
| Deploy a version that starts but is wrong | A written procedure gets the previous version back | B7 |
| Stop the app | The alarm reaches the owner | E2 |
| Rotate the database password while the app runs | The app keeps working | F5 |
| Restore the database from a backup, to a new instance | The data is there. Delete the copy afterwards | F3 |
| Move migrations into their own pipeline step, then make one fail | The deploy stops and the old version keeps running | F1 |

- **Done when:** each test has a recorded result. Then copy what worked back into the `poc` repo, update the statuses in its `REQUIREMENTS.md`, and ask me whether to pause the site.

## Known traps

Each of these either cost time in experiment 1 or was found while writing this brief.

**Template** (generated and built with SDK 11.0.101 while writing this):
- It's set up for SQLite. Delete `Data/app.db`, its entry in the `.csproj` and the SQLite package, and **delete the supplied migration and generate a new one**: migrations are specific to a database.
- It has no roles switched on. Add `.AddRoles<IdentityRole>()`, and check that role claims reach the client through `AddAuthenticationStateSerialization`.
- It sets `RequireConfirmedAccount = true` with an email sender that does nothing, so no user could sign in. Set it to `false`.
- It includes sign-up, external login, forgotten-password and email-confirmation pages. Remove the **endpoints**, not just the links, for what we don't use. An unused sign-up page that still answers is open registration.
- Client pages may be pre-rendered on the server, where the client's Refit interfaces aren't registered. Simplest fix: turn pre-rendering off.

**Database password rotation:** RDS rotates the managed password on a schedule (every 7 days by default, as far as I know; confirm it). If ECS passed the password in at task start, the app would break days later, after the demo looked finished. So the app must fetch it from Secrets Manager at runtime, using Npgsql's password provider on `NpgsqlDataSourceBuilder`. Test it by rotating the secret once while the app runs.

**Migrations:** during a deploy the old version keeps running against the already-migrated database, and a rollback leaves the new schema in place. Migrations must therefore only add things, such as nullable columns.

**Database connection:** require TLS. `SSL Mode=Require` encrypts without checking the server's certificate, which is an acceptable POC shortcut to list in the README.

**ASP.NET Core:**
- Behind the ALB, set `ASPNETCORE_FORWARDEDHEADERS_ENABLED=true`, or cookies aren't marked Secure and redirects use the wrong scheme.
- The ALB calls `/health` over plain HTTP, so it must not redirect to HTTPS.
- Rejecting a large upload before reading it makes browsers show "connection was reset" instead of the message. Experiment 1's `Program.cs` drains the body first. Test it in a browser with an 11 MB and a 40 MB file.

**FastEndpoints and Refit** (versions and .NET 11 support checked while writing this; the combination hasn't been built):
- **401 and 403:** Identity's cookie redirects to a login page by default. ASP.NET Core skips that for API endpoints it recognises, but don't assume it recognises FastEndpoints. Test it, and if needed override the cookie's redirect events for `/api`.
- **Antiforgery:** these calls are authenticated by cookie, so every state-changing one needs protection. FastEndpoints has it **off by default**: it needs `UseAntiforgeryFE()` before `UseFastEndpoints()`, and `EnableAntiforgery()` on each endpoint. Its docs describe this for form posts, so check that it also covers the JSON and `DELETE` calls; if not, validate with `IAntiforgery` in a shared pre-processor. Send the token as a header from one `DelegatingHandler` on the Refit clients. Test that a call without the token is rejected.
- **Uploads:** the endpoint needs `AllowFileUploads()`. On the client, use Refit's `[Multipart]` with a `StreamPart`, and raise the limit on Blazor's `OpenReadStream`, which is 500 KB by default. Make sure FastEndpoints' own body size limit doesn't bring back the "connection was reset" problem above.
- **Errors:** Refit throws `ApiException` for error responses when a method returns `Task<T>`. Handle that in one place, show the API's validation message to the user, and send them to sign in on a 401.
- **Trimming:** the published client has unused code removed, which can break code that works in development. Test uploads and lists in the **published container**, not only with `dotnet run`.

**GitHub and AWS:**
- A job that uses a GitHub `environment:` gets a different OIDC subject, and neither role will trust it. Don't use one.
- The shell's `AWS_PROFILE` may point to a profile with invalid keys. Set it explicitly for every AWS and Terraform command.
- SSO sign-in has expired early, within about an hour. Terraform then reports "No valid credential sources found". Ask me to sign in again.
- The apply role can only manage IAM roles and log groups whose names start with `sum-history-dev`. Name things accordingly.

**Testing in a browser:** if Firefox is installed as a snap, as it is by default on Ubuntu, it can't read `/tmp`. Put its profile and any upload files under `~/snap/firefox/common`, and clean up afterwards.

## Cost

While running, **roughly $56 USD a month**: about $40 for what experiment 1 ran, plus about $13 for the database ($0.018 an hour), $2.50 for its storage and $0.40 for the secret. Prices checked for `ca-central-1` on 2026-12-12.

Paused (`infra/app` destroyed), about 50 to 60 cents, mostly the DNS zone. Experiment 1's leftovers cost about the same again, separately.

**To pause:** `terraform destroy -var image_tag=none` in `infra/app`, then `gh workflow disable deploy.yml`, or the next merge will bring it all back. This **deletes every user and result**. On the next deploy the first admin is recreated from the SSM parameters.

## Out of scope (mention in README, don't build)

Aspire · public sign-up, email, external login, two-factor and passkeys · a separate least-privilege database user (the app uses the master user) · Multi-AZ and read replicas · more than one environment or task · preview environments · NAT or private subnets for the app · WAF · monitoring beyond CloudWatch logs, a budget alert and one alarm · tighter least-privilege IAM.

## Teardown (README)

1. `terraform destroy -var image_tag=none` in `infra/app`. Do this first; it's where the money goes.
2. Empty the ECR repository and the state bucket, including old object versions, then `terraform destroy` in `infra/bootstrap`. This also removes the NS record from the parent domain.
3. Delete the two SSM parameters.
4. Optionally, close the `sum-history-dev` account.

## Results (fill in as you go)

Time counts from creating the empty GitHub repo. The new AWS account is created before that, so record it separately.

| Milestone | Experiment 1 | Experiment 2 |
|---|---|---|
| AWS account and sign-in set up | about 31m (included in the total) | |
| App working locally, with tests | 0h 46m | |
| State bucket, ECR and pipeline roles in place | 1h 45m | |
| App live over HTTPS | 2h 30m (by hand) | (by pipeline) |
| First pipeline deploy finished | 2h 48m | |
| Change with a migration live | not applicable | |
| **Claude working / waiting on owner** | about 35m / 2h 05m | |

For a fair comparison, take about 31 minutes off experiment 1's times from the second milestone on, or add experiment 2's account setup time to its total.

Also note every failed pipeline run and its cause. Those are the real cost of creating everything through the pipeline.
