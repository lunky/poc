# Starting a new project from this template

From an empty AWS account to an app deployed by its pipeline. Steps marked **you** need a browser, a decision or
an approval; the rest can be done by an agent. `scripts/new-project.sh` does the mechanical parts and checks the
rest: run it with no arguments for its usage.

Allow about an hour of your own time, most of it in steps 1 and 6. In sum-history the waiting, not the work, set
the pace: have the sign-ins ready before you start, and decide up front what an agent may do without asking.

## 1. AWS account and sign-in (you)

1. In AWS Organizations, create an account for the project, e.g. `<name>-dev`. A separate account keeps its
   permissions, costs and teardown separate from everything else.
2. In IAM Identity Center, give your user `AdministratorAccess` on the new account, and on the account that holds
   the parent domain (often the management account). Bootstrap adds one NS record there.
3. Add a profile for each to `~/.aws/config`, using your existing `sso-session`:

   ```ini
   [profile <name>-dev]
   sso_session = <your session>
   sso_account_id = <new account id>
   sso_role_name = AdministratorAccess
   region = ca-central-1

   [profile parent-dns]
   sso_session = <your session>
   sso_account_id = <parent domain's account id>
   sso_role_name = AdministratorAccess
   region = ca-central-1
   ```

4. Sign in: `aws sso login --profile <name>-dev`. One sign-in covers both profiles.

## 2. Copy the template

```bash
cd ~/devel/poc && git pull
scripts/new-project.sh new <name> ~/devel/<name> --verify
cd ~/devel/<name>
gh repo create <owner>/<name> --public --source . --push     # private repos need a paid plan for branch protection
```

The copy builds, passes its tests and has no trace of the template's name. It leaves out this repo's `BRIEF*.md`:
write a new `BRIEF.md` for the project, using `BRIEF2.md` here as a model (requirements, decisions, slices,
security rules, results).

## 3. Settings

```bash
scripts/new-project.sh tfvars --account-id <new account id> --domain <name>.<parent domain> \
  --parent-domain <parent domain> --parent-account-id <parent domain's account id> \
  --alert-email <address> --parent-profile parent-dns
```

This writes both `terraform.tfvars` files, which git ignores, and looks up the GitHub repo's IDs that the
pipeline's roles will trust. Nothing private goes into a committed file.

## 4. Check, then bootstrap (you approve)

```bash
scripts/new-project.sh check      # exit 2 means: ready to bootstrap, not yet to deploy
cd infra/bootstrap && terraform init && terraform plan
```

Read the plan, then `terraform apply`. It creates IAM roles, so it is yours to approve. **Keep
`infra/bootstrap/terraform.tfstate`**: it is the only record of these resources.

## 5. After bootstrap

1. **You:** click the link AWS emails to the alert address, or the site-down alarm reaches nobody.
2. Create the app's settings in SSM, as the README's "AWS setup" describes. You type the values; nothing should
   print them.
3. `scripts/new-project.sh github`: sets the repo variables from bootstrap's outputs, protects `main`, and turns
   on Dependabot alerts and security updates.
4. `scripts/new-project.sh check` should now end with "Ready to deploy".

## 6. First deploy (you merge)

Make a change on a branch, open a pull request, check its plan, merge it. The first deploy creates everything in
`infra/app` and takes longer than later ones. The site-down alarm goes off for a couple of minutes while the
new load balancer starts reporting; expect an "ALARM" and an "OK" email.

## Known traps

- **The clock.** A machine that slept can drift minutes or hours; AWS then rejects every request with
  `SignatureDoesNotMatch`. `check` compares the clock with AWS's. On Debian: `sudo systemctl restart
  systemd-timesyncd`.
- **Signing in as root.** The browser sign-in may pick the root user and offer to overwrite the `default` profile.
  Decline, and use Identity Center profiles only. `check` fails a profile signed in as root.
- **Expired sign-ins.** SSO sessions last hours. If commands start failing with token errors, sign in again.
- **Load balancer permissions.** Creating one needs `ec2:GetSecurityGroupsForVpc` and
  `ec2:ValidateSecurityGroupQuotasForInterface`. The apply role has them now; remember them if you trim it.
- **A database.** This template has none. For PostgreSQL on RDS, with a managed password, migrations as their own
  deploy step, and tested restore and rotation, copy from [sum-history](https://github.com/lunky/sum-history).
- **Small `/tmp`.** Two copies of the AWS provider are about 800 MB; where `/tmp` is a small RAM disk, `--verify`
  can run out of space. It shares one download between the two configurations.

## Tearing down

See the README's "Teardown". Destroy `infra/app` first; disable the Deploy workflow, or the next merge recreates it.
