#!/usr/bin/env bash
# Starts a new project from this template, and checks that it is ready to bootstrap and deploy.
# See NEW-PROJECT.md for the whole process; run with no arguments for usage.
#
# Nothing here creates or changes anything in AWS. `github` changes the GitHub repo's settings.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/new-project.sh <command> [options]

  new <name> <dir> [--verify]   Copy this template to <dir>, renamed to <name> (lowercase, words joined by -).
                                --verify also builds, tests and validates the copy.
  tfvars [options]              Write the git-ignored terraform.tfvars files. Options, all required except where noted:
                                  --account-id <id>          the project's own AWS account
                                  --domain <name>            the app's address, e.g. app.example.com
                                  --parent-domain <name>     the Route 53 domain it sits under
                                  --parent-account-id <id>   the account that holds the parent domain
                                  --alert-email <address>    receives the budget and site-down alerts
                                  --parent-profile <name>    CLI profile for that account (default: default)
                                  --repo <owner/name>        GitHub repo (default: from the origin remote)
                                  --force                    overwrite existing files
  check                         Check what is ready, before bootstrap and before the first deploy. Changes nothing.
                                Exit status 0: all ready; 1: not ready to bootstrap; 2: bootstrap ready, deploy not.
  github [--dry-run]            After bootstrap is applied: set the repo's variables from its outputs, protect main
                                and turn on Dependabot alerts and security updates.

Commands other than `new` run in the project's root. Add -C <dir> before the command to run elsewhere.
EOF
}

die() { echo "error: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "$1 is not installed"; }

# --- Reading the project's own files, so nothing here goes stale when the template changes ---

# The default of a Terraform variable: tf_default <file> <variable>
tf_default() {
  awk -v v="$2" '
    $0 ~ "^variable \"" v "\"" { inside = 1 }
    inside && /^}/ { exit }
    inside && /^[[:space:]]*default[[:space:]]*=/ { sub(/^[^"]*"/, ""); sub(/".*$/, ""); print; exit }
  ' "$1"
}

# A value from a terraform.tfvars file: tfvar <file> <name>
tfvar() {
  [ -f "$1" ] || return 0
  sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "$1" | head -1
}

project_name() {
  local name
  name=$(tf_default infra/bootstrap/variables.tf project)
  [ -n "$name" ] || die "can't find the project's name in infra/bootstrap/variables.tf. Run this in the project's root"
  echo "$name"
}

# xlsx-sum -> XlsxSum
pascal() {
  local IFS=- word out=""
  for word in $1; do out+="${word^}"; done
  echo "$out"
}

# "owner/name" of the origin remote, if it is on GitHub
origin_repo() {
  git remote get-url origin 2>/dev/null | sed -nE 's#^(https://github\.com/|git@github\.com:)([^/]+/[^/]+)$#\2#p' | sed 's#\.git$##'
}

# GitHub's OIDC subject prefix, with the immutable owner and repo IDs: repo:owner@123/name@456
subject_prefix() {
  gh api "repos/$1" --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"'
}

# --- new ---

cmd_new() {
  local name="${1:-}" dest="${2:-}" verify=false
  [ "${3:-}" = "--verify" ] && verify=true
  if [ -z "$name" ] || [ -z "$dest" ]; then usage; exit 1; fi

  # Lowercase words joined by -, short enough for AWS's 32-character load balancer and target group names.
  [[ "$name" =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]] || die "the name must be lowercase letters and digits, words joined by -"
  [ ${#name} -le 24 ] || die "the name must be at most 24 characters"

  local template old_kebab old_pascal new_pascal
  template=$(git rev-parse --show-toplevel)
  old_kebab=$(cd "$template" && project_name)
  old_pascal=$(pascal "$old_kebab")
  new_pascal=$(pascal "$name")
  [ "$name" != "$old_kebab" ] || die "that is the template's own name"
  if [ -e "$dest" ] && [ -n "$(ls -A "$dest")" ]; then die "$dest isn't empty"; fi

  mkdir -p "$dest"
  dest=$(cd "$dest" && pwd)
  echo "Copying $old_kebab to $dest as $name"

  # Every file git knows about or would add, as it is now. Not ignored files such as terraform.tfvars and state,
  # and not this template's own experiment briefs.
  (cd "$template" && git ls-files -z --cached --others --exclude-standard) |
    while IFS= read -r -d '' f; do
      [ -e "$template/$f" ] || continue # deleted but not committed
      case "$f" in BRIEF*.md) continue ;; esac
      mkdir -p "$dest/$(dirname "$f")"
      cp -p "$template/$f" "$dest/$f"
    done

  # Rename inside files, then the files and folders themselves, deepest first.
  grep -rlIZ -e "$old_kebab" -e "$old_pascal" "$dest" | xargs -0 -r sed -i -e "s/$old_kebab/$name/g" -e "s/$old_pascal/$new_pascal/g"
  find "$dest" -depth \( -name "*$old_pascal*" -o -name "*$old_kebab*" \) | while IFS= read -r p; do
    local base=${p##*/}
    base=${base//$old_pascal/$new_pascal}
    mv "$p" "${p%/*}/${base//$old_kebab/$name}"
  done

  # Anything left over would end up in AWS under the template's name.
  if [[ "$name" != *"$old_kebab"* && "$new_pascal" != *"$old_pascal"* ]]; then
    local left
    left=$(grep -rIil -e "${old_kebab//-/.\\?}" "$dest" || true)
    [ -z "$left" ] || die "the template's name is still in: $left"
  fi

  # The new namespace can sort differently among the usings, which the build treats as an error.
  if command -v dotnet >/dev/null; then
    echo "Re-sorting usings for the new namespace"
    (cd "$dest" && dotnet format >/dev/null)
  else
    echo "warning: dotnet isn't installed, so run 'dotnet format' in $dest before building" >&2
  fi

  (
    cd "$dest"
    git init -q -b main
    git add -A
    if git config user.email >/dev/null; then
      git commit -q -m "Start from the $old_kebab template ($(git -C "$template" rev-parse --short HEAD))"
      echo "Created a git repo with one commit"
    else
      echo "Created a git repo; nothing committed, because git has no user.email"
    fi
  )

  if $verify; then
    echo "Verifying the copy"
    (
      cd "$dest"
      dotnet build
      dotnet format --no-restore --verify-no-changes
      dotnet test --no-build
      terraform fmt -check -recursive infra
      # Both configurations use the same providers: download them once.
      if [ -z "${TF_PLUGIN_CACHE_DIR:-}" ]; then
        TF_PLUGIN_CACHE_DIR=$(mktemp -d)
        export TF_PLUGIN_CACHE_DIR
        trap 'rm -rf -- "${TF_PLUGIN_CACHE_DIR:?}"' EXIT
      fi
      for d in infra/app infra/bootstrap; do
        terraform -chdir="$d" init -backend=false -input=false >/dev/null
        terraform -chdir="$d" validate
      done
    )
  fi

  cat <<EOF

Done. Next, from NEW-PROJECT.md:
  cd $dest
  gh repo create <owner>/$name --private --source . --push    # or --public
  scripts/new-project.sh tfvars --account-id ... --domain ... (see usage)
  scripts/new-project.sh check
EOF
}

# --- tfvars ---

cmd_tfvars() {
  local account="" domain="" parent_domain="" parent_account="" email="" parent_profile="default" repo="" force=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --account-id) account="$2"; shift 2 ;;
      --domain) domain="$2"; shift 2 ;;
      --parent-domain) parent_domain="$2"; shift 2 ;;
      --parent-account-id) parent_account="$2"; shift 2 ;;
      --alert-email) email="$2"; shift 2 ;;
      --parent-profile) parent_profile="$2"; shift 2 ;;
      --repo) repo="$2"; shift 2 ;;
      --force) force=true; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  project_name >/dev/null
  [ -n "$repo" ] || repo=$(origin_repo)

  local missing=()
  [ -n "$account" ] || missing+=(--account-id)
  [ -n "$domain" ] || missing+=(--domain)
  [ -n "$parent_domain" ] || missing+=(--parent-domain)
  [ -n "$parent_account" ] || missing+=(--parent-account-id)
  [ -n "$email" ] || missing+=(--alert-email)
  [ -n "$repo" ] || missing+=("--repo (no GitHub origin remote yet)")
  [ ${#missing[@]} -eq 0 ] || die "missing: ${missing[*]}"

  [[ "$account" =~ ^[0-9]{12}$ ]] || die "--account-id must be 12 digits"
  [[ "$parent_account" =~ ^[0-9]{12}$ ]] || die "--parent-account-id must be 12 digits"
  [ "$account" != "$parent_account" ] || die "the project needs its own account, not the parent domain's"
  [[ "$domain" == *".$parent_domain" ]] || die "--domain must be under --parent-domain"
  [[ "$email" == *@*.* ]] || die "--alert-email doesn't look like an email address"

  local prefix
  need gh
  prefix=$(subject_prefix "$repo") || die "can't read $repo on GitHub. Create the repo first"

  for f in infra/bootstrap/terraform.tfvars infra/app/terraform.tfvars; do
    [ ! -e "$f" ] || $force || die "$f exists. Use --force to overwrite it"
  done
  # Neither file is committed: .gitignore covers *.tfvars.
  git check-ignore -q infra/bootstrap/terraform.tfvars || die "git doesn't ignore terraform.tfvars; fix .gitignore first"

  cat >infra/bootstrap/terraform.tfvars <<EOF
aws_account_id        = "$account"
domain_name           = "$domain"
parent_domain         = "$parent_domain"
parent_dns_account_id = "$parent_account"
parent_dns_profile    = "$parent_profile"
alert_email           = "$email"
github_subject_prefix = "$prefix"
EOF
  cat >infra/app/terraform.tfvars <<EOF
aws_account_id = "$account"
domain_name    = "$domain"
EOF
  echo "Wrote infra/bootstrap/terraform.tfvars and infra/app/terraform.tfvars (both git-ignored)"
  echo "GitHub OIDC subject prefix for $repo: $prefix"
}

# --- check ---

failed_bootstrap=0
failed_deploy=0
ok() { printf '  \033[32mok\033[0m    %s\n' "$*"; }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; [ "$stage" = bootstrap ] && failed_bootstrap=1 || failed_deploy=1; }

# Signed in, to the expected account, and not as the root user: check_profile <profile> <account> <what>
check_profile() {
  local arn
  if ! grep -qx -- "$1" < <(aws configure list-profiles 2>/dev/null); then
    bad "$3: there is no profile $1 in ~/.aws/config. See NEW-PROJECT.md"
    return 1
  fi
  if ! arn=$(aws sts get-caller-identity --profile "$1" --query Arn --output text 2>&1); then
    bad "$3: profile $1 can't sign in. Try: aws sso login --profile $1"
    return 1
  fi
  local acct
  acct=$(cut -d: -f5 <<<"$arn")
  if [ "$acct" != "$2" ]; then
    bad "$3: profile $1 is signed in to the wrong account ($acct, expected $2)"
    return 1
  elif [[ "$arn" == *":root" ]]; then
    bad "$3: profile $1 is signed in as the root user. Use an Identity Center role"
    return 1
  else
    ok "$3: profile $1 signed in to $acct as ${arn##*/}"
  fi
}

cmd_check() {
  local project env region profile bvars avars
  project=$(project_name)
  env=$(tf_default infra/app/variables.tf environment)
  region=$(tf_default infra/bootstrap/variables.tf region)
  bvars=infra/bootstrap/terraform.tfvars
  avars=infra/app/terraform.tfvars
  profile=$(tfvar $bvars aws_profile)
  [ -n "$profile" ] || profile=$(tf_default infra/bootstrap/variables.tf aws_profile)

  local stage=bootstrap
  echo "Before bootstrap ($project):"

  # Tools, at the versions the repo pins.
  local tool missing_tools=()
  for tool in git dotnet terraform aws gh docker jq curl; do command -v $tool >/dev/null || missing_tools+=("$tool"); done
  if [ ${#missing_tools[@]} -eq 0 ]; then ok "tools installed"; else bad "not installed: ${missing_tools[*]}"; fi

  local sdk have_sdk tf want_tf
  sdk=$(sed -nE 's/.*"version"[[:space:]]*:[[:space:]]*"([0-9]+\.[0-9]+)\..*/\1/p' global.json)
  if have_sdk=$(dotnet --version 2>/dev/null) && [[ "$have_sdk" == "$sdk."* ]]; then ok ".NET SDK $have_sdk (global.json: $sdk)"
  else bad ".NET SDK ${have_sdk:-none}, but global.json wants $sdk"; fi
  want_tf=$(sed -nE 's/^[[:space:]]*TERRAFORM_VERSION:[[:space:]]*"?([0-9.]+)"?.*/\1/p' .github/workflows/pr.yml | head -1)
  tf=$(terraform version -json 2>/dev/null | sed -nE 's/.*"terraform_version":[[:space:]]*"([^"]+)".*/\1/p')
  if [ -n "$tf" ] && [ "$tf" = "$want_tf" ]; then ok "Terraform $tf"
  else bad "Terraform ${tf:-none}, but the pipeline uses $want_tf; install the same version"; fi
  if docker info >/dev/null 2>&1; then ok "Docker is running"; else bad "Docker isn't running (needed to build the image)"; fi

  # GitHub.
  local repo
  repo=$(origin_repo)
  if ! gh auth status >/dev/null 2>&1; then bad "gh isn't signed in. Run: gh auth login"
  elif [ -z "$repo" ]; then bad "no GitHub origin remote. Run: gh repo create ... --source . --push"
  elif ! gh api "repos/$repo" --jq .id >/dev/null 2>&1; then bad "can't read $repo on GitHub"
  else ok "GitHub repo $repo"; fi

  # Settings.
  if [ ! -f $bvars ] || [ ! -f $avars ]; then
    bad "terraform.tfvars missing. Run: scripts/new-project.sh tfvars ..."
  else
    ok "terraform.tfvars files exist"
    local want_prefix have_prefix
    have_prefix=$(tfvar $bvars github_subject_prefix)
    if [ -n "$repo" ] && want_prefix=$(subject_prefix "$repo" 2>/dev/null); then
      if [ "$have_prefix" = "$want_prefix" ]; then ok "OIDC subject prefix matches $repo"
      else bad "github_subject_prefix is '${have_prefix:-unset}', but $repo needs '$want_prefix'. The pipeline's roles would trust the wrong repo"; fi
    fi
    if [ "$(tfvar $avars aws_account_id)" = "$(tfvar $bvars aws_account_id)" ] &&
      [ "$(tfvar $avars domain_name)" = "$(tfvar $bvars domain_name)" ]; then
      ok "app and bootstrap settings agree"
    else
      bad "infra/app and infra/bootstrap terraform.tfvars disagree on the account or domain"
    fi
  fi

  # The clock: AWS rejects requests more than 5 minutes off, and a laptop that slept can drift further.
  local aws_date skew
  if aws_date=$(curl -sI -m 10 "https://sts.$region.amazonaws.com" | sed -nE 's/^[Dd]ate: (.*)\r?$/\1/p') && [ -n "$aws_date" ]; then
    skew=$(($(date +%s) - $(date -d "$aws_date" +%s)))
    if [ ${skew#-} -le 60 ]; then ok "clock within ${skew#-}s of AWS"
    else bad "clock is ${skew}s off AWS's time. Fix it first, e.g. sudo systemctl restart systemd-timesyncd"; fi
  else
    bad "can't reach AWS to compare the clock"
  fi

  # AWS sign-in, for the project's account and the parent domain's.
  local account parent_account parent_profile parent_domain
  account=$(tfvar $bvars aws_account_id)
  parent_account=$(tfvar $bvars parent_dns_account_id)
  parent_domain=$(tfvar $bvars parent_domain)
  parent_profile=$(tfvar $bvars parent_dns_profile)
  [ -n "$parent_profile" ] || parent_profile=$(tf_default infra/bootstrap/variables.tf parent_dns_profile)
  if [ -n "$account" ]; then
    check_profile "$profile" "$account" "project account" || true
    if check_profile "$parent_profile" "$parent_account" "parent domain" 2>/dev/null; then
      local zones
      zones=$(aws route53 list-hosted-zones-by-name --profile "$parent_profile" --dns-name "$parent_domain." \
        --query "length(HostedZones[?Name=='$parent_domain.' && !Config.PrivateZone])" --output text 2>/dev/null || echo 0)
      if [ "$zones" = 1 ]; then ok "parent domain $parent_domain is a public zone there"
      else bad "parent domain $parent_domain: expected one public hosted zone in $parent_account, found ${zones:-none}"; fi
    fi
  fi

  stage=deploy
  echo
  echo "Before the first deploy:"
  local state_bucket=""
  if [ -f infra/bootstrap/terraform.tfstate ] && state_bucket=$(terraform -chdir=infra/bootstrap output -raw state_bucket 2>/dev/null); then
    ok "bootstrap applied (state bucket $state_bucket)"
  else
    bad "bootstrap not applied yet. See NEW-PROJECT.md"
  fi

  if [ -n "$account" ] && aws sts get-caller-identity --profile "$profile" >/dev/null 2>&1; then
    # The app's settings in SSM: their names come from infra/app/ecs.tf. Only names are read, never values.
    local sub names=() n have
    sub=$(sed -nE 's#.*parameter/\$\{var\.project\}/\$\{var\.environment\}/([^"]+)".*#\1#p' infra/app/ecs.tf | head -1)
    while IFS= read -r n; do names+=("/$project/$env/$sub/$n"); done < <(sed -nE 's#.*"\$\{local\.parameter_arn_prefix\}/([^"]+)".*#\1#p' infra/app/ecs.tf)
    if [ ${#names[@]} -eq 0 ]; then
      bad "can't find the app's SSM parameters in infra/app/ecs.tf"
    else
      for n in "${names[@]}"; do
        have=$(aws ssm describe-parameters --profile "$profile" --region "$region" \
          --parameter-filters "Key=Name,Values=$n" --query 'Parameters[0].Type' --output text 2>/dev/null || true)
        if [ "$have" = SecureString ]; then ok "SSM parameter $n"
        elif [ "$have" = None ] || [ -z "$have" ]; then bad "SSM parameter $n doesn't exist. See README, AWS setup"
        else bad "SSM parameter $n is a $have, not a SecureString"; fi
      done
    fi

    # The alert email must be confirmed, or the alarm reaches nobody.
    local topic pending
    topic="arn:aws:sns:$region:$account:$project-alerts"
    if pending=$(aws sns list-subscriptions-by-topic --profile "$profile" --region "$region" --topic-arn "$topic" \
      --query "Subscriptions[?Protocol=='email'].SubscriptionArn" --output text 2>/dev/null); then
      case "$pending" in
        "" | None) bad "no email subscription on $topic" ;;
        *PendingConfirmation*) bad "the alert email isn't confirmed yet. Click the link AWS sent" ;;
        *) ok "alert email confirmed" ;;
      esac
    elif [ -n "$state_bucket" ]; then
      bad "can't read the alerts topic $topic"
    fi
  fi

  if [ -n "$repo" ] && [ -n "$state_bucket" ]; then
    local name want got mismatched=()
    while IFS='=' read -r name want; do
      got=$(gh variable get "$name" --repo "$repo" 2>/dev/null || true)
      [ "$got" = "$want" ] || mismatched+=("$name")
    done < <(repo_variables)
    if [ ${#mismatched[@]} -eq 0 ]; then ok "repo variables match bootstrap's outputs"
    else bad "repo variables missing or out of date: ${mismatched[*]}. Run: scripts/new-project.sh github"; fi
    local contexts
    contexts=$(gh api "repos/$repo/branches/main/protection" --jq '.required_status_checks.contexts | sort | join(",")' 2>/dev/null || true)
    if [ "$contexts" = "checks,plan" ]; then ok "main is protected, requiring checks and plan"
    else bad "main isn't protected as expected. Run: scripts/new-project.sh github"; fi
  fi

  echo
  if [ $failed_bootstrap = 1 ]; then echo "Not ready to bootstrap."; exit 1; fi
  if [ $failed_deploy = 1 ]; then echo "Ready to bootstrap; not ready to deploy."; exit 2; fi
  echo "Ready to deploy: merge to main, or run the Deploy workflow."
}

# --- github ---

# NAME=value lines for the repo variables the workflows read
repo_variables() {
  local out
  out=$(terraform -chdir=infra/bootstrap output -json) || die "can't read bootstrap's outputs. Has it been applied?"
  # shellcheck disable=SC2016 # jq's own $k, not the shell's
  local get='def o($k): .[$k].value // error("bootstrap has no output \($k)");'
  echo "AWS_ACCOUNT_ID=$(tfvar infra/bootstrap/terraform.tfvars aws_account_id)"
  echo "AWS_REGION=$(tf_default infra/bootstrap/variables.tf region)"
  echo "DOMAIN_NAME=$(tfvar infra/bootstrap/terraform.tfvars domain_name)"
  jq -r "$get"'
    "AWS_PLAN_ROLE_ARN=\(o("plan_role_arn"))",
    "AWS_APPLY_ROLE_ARN=\(o("apply_role_arn"))",
    "ECR_REPOSITORY_URL=\(o("ecr_repository_url"))",
    "TF_STATE_BUCKET=\(o("state_bucket"))"' <<<"$out"
}

cmd_github() {
  local dry=false
  [ "${1:-}" = "--dry-run" ] && dry=true
  need gh
  need jq
  project_name >/dev/null
  local repo vars
  repo=$(origin_repo)
  [ -n "$repo" ] || die "no GitHub origin remote"
  vars=$(repo_variables)

  local name value
  while IFS='=' read -r name value; do
    [ -n "$value" ] || die "$name would be empty. Check infra/bootstrap/terraform.tfvars"
    if $dry; then echo "would set $name=$value"; else gh variable set "$name" --repo "$repo" --body "$value"; fi
  done <<<"$vars"

  # main only changes through pull requests whose checks and plan pass, for admins too. No review is required,
  # because one person owns the repo; raise required_approving_review_count when there are more.
  local protection='{
    "required_status_checks": {"strict": false, "contexts": ["checks", "plan"]},
    "enforce_admins": true,
    "required_pull_request_reviews": {"required_approving_review_count": 0},
    "restrictions": null
  }'
  if $dry; then
    echo "would protect main: $(jq -c . <<<"$protection")"
    echo "would turn on Dependabot alerts and security updates"
    return
  fi
  gh api -X PUT "repos/$repo/branches/main/protection" --input - <<<"$protection" >/dev/null ||
    die "couldn't protect main. Private repos need a paid GitHub plan for this"
  echo "Protected main"
  gh api -X PUT "repos/$repo/vulnerability-alerts" >/dev/null && gh api -X PUT "repos/$repo/automated-security-fixes" >/dev/null
  echo "Turned on Dependabot alerts and security updates"
}

# --- main ---

if [ "${1:-}" = "-C" ]; then
  [ -n "${2:-}" ] || die "-C needs a directory"
  cd "$2"
  shift 2
fi
command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  new) cmd_new "$@" ;;
  tfvars) cmd_tfvars "$@" ;;
  check) cmd_check "$@" ;;
  github) cmd_github "$@" ;;
  -h | --help | help | "") usage ;;
  *) usage; exit 1 ;;
esac
