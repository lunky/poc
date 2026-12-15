# Requirements for an app and its pipeline

What a new app needs before we call it deployable, and why. This repo is the **reference**: working code to copy.
This file says which parts of it are deliberate, what to change per app, and what is still missing.

- Requirements describe the **outcome**. The tool that achieves it belongs in the reference.
- Skipping a requirement is fine if it is written down. See [Exceptions](#exceptions).
- Don't build reference code for an untested item until an app needs it. Then copy it back here.

**Status** describes the reference, not your app:

| Status | Meaning |
|---|---|
| **Proven** | Working code here that has run for real |
| **Partial** | Some of it is here, or it is configured but has never been exercised |
| **Untested** | No reference code yet |

## 1. Questionnaire

Answer these first. Each "yes" adds a group from section 3.

| Question | If yes, add |
|---|---|
| Does it store data in a database? | [Database](#database) |
| Does it depend on a database, queue or other service? | [Dependencies](#dependencies) |
| Do people use it through a browser? | [User interface](#user-interface) |
| Does it do work outside a request (queues, schedules)? | [Background work](#background-work) |
| Does it have user accounts or hold personal data? | [Accounts and personal data](#accounts-and-personal-data) |
| Will anyone rely on it being up? | [Production use](#production-use) |

## 2. Always required

### Checks before merge

| ID | Requirement | Why | Status | Reference, or what is missing |
|---|---|---|---|---|
| A1 | Build and tests pass on every pull request, and again before deploy | `main` deploys straight away | Proven | `pr.yml`, `deploy.yml` |
| A2 | Failing checks block the merge | Otherwise A1 is only advice | Proven | Branch protection on `main` requires `checks` and `plan`, including for admins. It is a repo setting, so each new repo needs it |
| A3 | Code is linted and format-checked | Reviews can focus on behaviour | Proven | `.editorconfig`, `Directory.Build.props`, `pr.yml` |
| A4 | Dependencies and images are scanned, and someone acts on the results | Most known vulnerabilities arrive in packages | Partial | `dependabot.yml` proposes updates, and Dependabot alerts and security updates are on. Those two are repo settings, so each new repo needs them. ECR scans images on push, but nothing reads the results |
| A5 | Secrets can't be committed unnoticed | A pushed secret has to be treated as leaked | Partial | GitHub secret scanning and push protection are on. They are repo settings, so each new repo needs checking |
| A6 | Infrastructure changes are shown on the pull request | Reviewers see what will be changed or destroyed | Proven | `plan` job in `pr.yml` |

### Deploy

| ID | Requirement | Why | Status | Reference, or what is missing |
|---|---|---|---|---|
| B1 | Merging is the only step needed to release | Repeatable, and recorded in git | Proven | `deploy.yml` |
| B2 | Each image is tagged with its commit | You can tell exactly what is running | Proven | `IMAGE_TAG` in `deploy.yml` |
| B3 | One deploy at a time, never cancelled midway | Interrupting `terraform apply` can leave things half-changed | Proven | `concurrency` in `deploy.yml` |
| B4 | The app has a health check that needs no sign-in | The load balancer and the pipeline both use it | Proven | `/health`, `load_balancer.tf` |
| B5 | The pipeline checks that the **new** version is the one running | After a rollback the old version still answers `/health` | Proven | Last step of `deploy.yml`. Failed as it should after a rollback, in sum-history |
| B6 | A version that won't start is rolled back automatically | Limits the damage of a bad release | Proven | Circuit breaker in `ecs.tf`. Rolled back a version that crashed on startup, in sum-history; the site stayed up |
| B7 | There is a written, tested way to go back to an earlier version | Some bad releases start up fine | Proven | README, "Going back to an earlier version". About 8 minutes, in sum-history |

### Access and secrets

| ID | Requirement | Why | Status | Reference, or what is missing |
|---|---|---|---|---|
| C1 | No cloud keys stored in GitHub | Stored keys leak and don't expire | Proven | OIDC in `github_oidc.tf` |
| C2 | Pull requests can't change the cloud or read app secrets. Only `main` can deploy | Anyone who can open a branch can edit the workflow | Proven | Separate plan and apply roles |
| C3 | The pipeline can't change its own permissions | Otherwise its limits mean little | Partial | Role name prefix in `apply_role.tf`. It can still give the app's roles any inline policy; a permissions boundary would stop that |
| C4 | Secrets never appear in git, Terraform variables or Terraform state | State is readable by the plan role | Proven | SSM parameters, referred to by ARN in `ecs.tf` |
| C5 | Third-party actions are pinned to commits | Tags can be moved to malicious code | Proven | Both workflows |

### Infrastructure

| ID | Requirement | Why | Status | Reference, or what is missing |
|---|---|---|---|---|
| D1 | Everything is in Terraform, apart from a listed set of manual steps | It can be rebuilt | Proven | `infra/`, README |
| D2 | State is remote, versioned, encrypted and locked | Losing or corrupting it means importing everything by hand | Partial | True for `infra/app`. **`infra/bootstrap` state is one local file with no backup** |
| D3 | Terraform refuses to run against the wrong account | An easy and expensive mistake | Proven | `allowed_account_ids` |
| D4 | Each app has its own AWS account | Keeps permissions, costs and mistakes separate | Proven | README |
| D5 | Public traffic is HTTPS only, and the certificate renews itself | Protects sign-ins; avoids expiry outages | Proven | `dns.tf`, `load_balancer.tf` |
| D6 | The app is reachable only through the load balancer | One way in | Proven | `security_groups.tf` |
| D7 | Resources are tagged with project, environment and stack | Costs and ownership are traceable | Proven | `default_tags` |
| D8 | Teardown is documented | Forgotten resources keep costing money | Proven | README |

### Running it

| ID | Requirement | Why | Status | Reference, or what is missing |
|---|---|---|---|---|
| E1 | Logs are collected, with a set retention period | Needed to debug; unlimited logs cost money | Proven | `ecs.tf`, 14 days |
| E2 | At least one alarm reaches a person when the app is down | Otherwise users are the monitoring | Proven | `infra/app/alarms.tf`. Emailed the owner when the app stopped, in sum-history, but after about 10 minutes, not 3. Can't see DNS or certificate problems |
| E3 | A budget alert is set | Catches surprises early | Partial | `infra/bootstrap/alerts.tf`. Validated, never applied |
| E4 | The app refuses to start if required settings are missing | Fails during the deploy, not in front of a user | Proven | `Program.cs` |

## 3. Required if it applies

All **untested** unless noted: this app has no database, background work or production users. [sum-history](https://github.com/lunky/sum-history), built from this template with PostgreSQL on RDS, has working code for F1 (a migration step in `infra/app/migrations.tf` that stopped a deploy when a migration failed), F3 (a restore to a new instance was tested) and F5 (the app kept working through a managed password rotation).

### Database

| ID | Requirement | Why |
|---|---|---|
| F1 | Migrations run once, as their own step, before the new version starts | Several tasks starting together would otherwise race, and a failed migration should stop the deploy |
| F2 | Every migration also works with the previous version of the app | Both run during a deploy, and a rollback doesn't undo the schema |
| F3 | Backups are automatic and a restore has been tested | An untested backup may not work |
| F4 | The database isn't reachable from the internet | One less way in |
| F5 | Password rotation doesn't break the running app | Managed passwords rotate on a schedule |
| F6 | Destroying or replacing the database takes a deliberate extra step | Applies run without an approval |

### Dependencies

| ID | Requirement | Why |
|---|---|---|
| G1 | Integration tests run against the real thing in a container, in the pull request | Fakes hide differences in behaviour |
| G2 | The load balancer's health check doesn't fail just because a dependency is down | Restarting healthy tasks won't fix the dependency |
| G3 | Calls have timeouts | One slow service shouldn't hang the app |

### User interface

| ID | Requirement | Why |
|---|---|---|
| H1 | Automated browser tests cover the main journeys | Some bugs only show up in a browser |
| H2 | It is checked in a real browser before release | Catches what tests miss. Done by hand for this app |
| H3 | Basic accessibility checks pass | People need to be able to use it |

### Background work

| ID | Requirement | Why |
|---|---|---|
| I1 | Failed work is retried, then set aside where someone can see it | Nothing is lost silently |
| I2 | Doing the same item twice is harmless | Queues can deliver more than once |
| I3 | An alarm fires when work fails or piles up | There is no user to notice |

### Accounts and personal data

| ID | Requirement | Why |
|---|---|---|
| J1 | Permissions are enforced on the server and covered by tests | Hiding a button protects nothing |
| J2 | Repeated failed sign-ins are slowed or locked out | Passwords get guessed. Missing here, see README |
| J3 | Deploys don't sign users out | Missing here, see README |
| J4 | Important actions are logged with who did them, and logs hold no personal data or secrets | Needed to investigate; logs are widely readable |
| J5 | Retention and deletion rules are written down and work | Often a legal duty |
| J6 | Someone has done a security review | Higher stakes |

### Production use

| ID | Requirement | Why |
|---|---|---|
| K1 | There is a staging environment, and the same image moves from it to production | What was tested is what ships |
| K2 | Production deploys need an approval | Here, merging applies at once |
| K3 | At least two tasks run, in different availability zones | Survives losing one |
| K4 | There is a named owner, and someone to call | Alarms need an audience |
| K5 | Targets for uptime and recovery time are agreed | They decide how much of the rest is worth paying for |

K2 has a trap: a job that uses a GitHub `environment:` gets a different OIDC subject, so the apply role's trust
policy must change with it.

## 4. What changes per app

| Input | Where |
|---|---|
| Project name | `project` in both `variables.tf` files, the IAM policy prefixes that follow it, the project and image names in the workflows, `ContainerRepository` in the `.csproj` |
| AWS account and CLI profile | `terraform.tfvars`, `aws_profile` |
| Region | `region` in both `variables.tf` files, and the backend in `infra/app/versions.tf` |
| Address, parent domain and the account that holds it | `terraform.tfvars` |
| GitHub repo identity | `github_subject_prefix`. It contains numeric IDs, so look it up for each repo |
| Port and health check path | `app_port`, `load_balancer.tf` |
| Size and number of tasks | `ecs.tf` |
| Secrets | SSM parameters, and `secrets` in `ecs.tf` |
| Alert email and monthly budget | `terraform.tfvars` in `infra/bootstrap` |
| AWS services used | Each new one needs permissions in `apply_role.tf`, and its secrets denied in `plan_role.tf` |

## 5. Setup order

Details are in the [README](README.md).

1. Create the AWS account and a CLI sign-in for it.
2. Create the GitHub repo. Turn on secret scanning, and Dependabot alerts and security updates.
3. Apply `infra/bootstrap` by hand, **back up its state**, and click the link in the email AWS sends to confirm alerts.
4. Create the app's secrets in SSM.
5. Set the GitHub repository variables from the bootstrap outputs.
6. Open a pull request. Once its checks have run, protect `main` and require them. Check the plan, and merge to deploy.

Step 6 creating everything from nothing is itself untested: here, `infra/app` was first applied by hand.

## 6. Shortcuts not to copy into production

- Only a `dev` environment, with no approval before apply.
- One task, so a failure means downtime.
- Tasks in public subnets with public IPs, to avoid paying for NAT.
- Plain HTTP between the load balancer and the app.
- Image tags can be overwritten.
- Pipeline roles broader than they should be. Comments in `infra/bootstrap` mark where.

The README's "Not done / would do next" section has the app-specific ones.

## Exceptions

Copy this table into the new app's README and fill it in.

| ID | Why it isn't met | Risk accepted by | Revisit when |
|---|---|---|---|
| *F1* | *Example: migrations run at app startup, because only one task runs* | *Name* | *A second task is added* |
