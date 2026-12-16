# AWS three-tier VPC on Terraform

A three-tier VPC in `ap-northeast-2`, written as four reusable modules and
composed by two environments. The infrastructure is ordinary. What this
repository is actually about is the operational side of it: remote state with
locking, keyless CI authentication, daily drift detection, static security
scanning, and a cost story for every resource that costs money.

## Status: not applied

**No environment in this repository has been applied. No AWS resource has been
created from this code.** The target account does not exist yet, so neither
`envs/dev` nor `envs/prod` nor `bootstrap/` has ever run `terraform apply`.

What has actually been run, and passes:

| Check | Where | Result |
| --- | --- | --- |
| `terraform fmt -check -recursive` | locally and in CI | passes |
| `terraform init -backend=false` + `terraform validate` | all three root configurations, locally and in CI | passes |
| `tflint --recursive` | CI | passes |
| `checkov` 3.4.15 | locally and in CI | 220 passed, 0 failed, 33 skipped |

Passing static checks is not the same claim as "this works". Everything that
only shows up at apply time — name-length limits, service quotas, timing
between dependent resources, instance-type availability in the region — is
still unverified. `envs/prod` in particular has never been applied and is not
intended to be: see the [cost table](#the-cost-of-one-demo-session).

The `plan` and `drift` workflows fail until the account exists and the three
repository variables are set. That is expected and the failure is an explicit
guard step, not a credentials exception. The full list is under
[what still blocks a first apply](#what-still-blocks-a-first-apply).

![Architecture](graph.svg)

## Run order

The order matters and is the first thing that trips people up: the S3 backend
cannot be initialised before the bucket that holds the state exists.

1. `bootstrap/` — on **local state**, from a shell with administrator
   credentials. Creates the state bucket, the lock table, the GitHub OIDC
   provider and the read-only CI role.
2. Repository variables — `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET`,
   `TF_LOCK_TABLE`, from `terraform output github_repository_variables`.
3. `envs/<env>/backend.hcl` — copied from `backend.hcl.example` and filled in.
   Not committed: it names a real bucket in a real account.
4. `terraform init -backend-config=backend.hcl`, then `plan`, then `apply`.
5. `make destroy ENV=dev` — see [turning it off](#turning-it-off).

Commands for each step are in [bootstrap, then apply](#bootstrap-then-apply).

## Layout

```
.
├── bootstrap/                  state bucket, lock table and CI roles. Local state.
├── modules/
│   ├── network/                VPC, three subnet tiers, IGW, NAT, route tables, flow logs
│   ├── alb/                    ALB, target group, listeners, sg-alb
│   ├── compute/                launch template, Auto Scaling group, instance role, sg-app
│   └── database/               RDS, subnet group, parameter group, sg-db
├── envs/
│   ├── dev/                    cheap. One NAT Gateway, single-AZ database, destroyable.
│   └── prod/                   available. NAT per AZ, Multi-AZ database, deletion protection.
├── .github/workflows/
│   ├── validate.yml            fmt, validate, tflint. No credentials.
│   ├── plan.yml                plan on pull requests, via OIDC, commented on the PR
│   ├── drift.yml               daily plan against the deployed state
│   └── security.yml            Checkov
├── Makefile                    including `make destroy`
└── graph.svg                   the diagram above
```

`modules/` holds no provider block and no backend. `envs/dev` and `envs/prod`
are the root configurations; each one composes the same four modules and
differs only in the answers it gives to the availability and cost questions.

## Bootstrap, then apply

The order matters, and it is the first thing that trips people up: the backend
cannot be initialised before the bucket that holds the state exists.

**1. Create the state backend and the CI roles.** `bootstrap/` keeps its state
on local disk, precisely because it is the thing that creates remote state.

```sh
cd bootstrap
cp terraform.tfvars.example terraform.tfvars   # edit github_repository
terraform init                                 # local state, no backend
terraform apply
terraform output github_repository_variables
```

This creates an S3 bucket with versioning, server-side encryption, public
access blocked and a policy that denies non-TLS requests; a DynamoDB lock
table with point-in-time recovery; the GitHub Actions OIDC identity provider;
and the read-only role CI assumes.

**2. Point an environment at the backend.**

```sh
cd ../envs/dev
cp backend.hcl.example backend.hcl             # fill in from the bootstrap outputs
cp terraform.tfvars.example terraform.tfvars
terraform init -backend-config=backend.hcl
```

The bucket name is not committed because it has to be globally unique, so it
cannot be a literal that works in anyone else's account. `backend.tf` holds an
empty `backend "s3" {}` block and the values arrive at init time. CI passes the
same values from repository variables.

**3. Plan, apply, and then tear it down.**

```sh
make plan ENV=dev
make apply ENV=dev
make destroy ENV=dev     # do this. See the cost table.
```

### Migrating the existing local state

If an environment already has a local `terraform.tfstate`, add the backend and
re-init: Terraform offers to copy it up.

```sh
terraform init -backend-config=backend.hcl -migrate-state
```

Confirm the state landed in S3 with `terraform state list` before deleting the
local copy, and keep the local file until the first remote plan comes back
clean.

## The security group chain

Every rule references the previous tier's **security group ID**, not a CIDR
block. A security group reference keeps working when an instance is replaced
and its address changes, and it cannot accidentally match a host nobody
intended.

| Link | From | To | Port | Rule |
| --- | --- | --- | --- | --- |
| 1 | internet | `sg-alb` | 443 and 80 | `cidr_ipv4 = var.ingress_cidr_blocks` |
| 2 | `sg-alb` | `sg-app` | app port only | `referenced_security_group_id = sg-alb` |
| 3 | `sg-app` | `sg-db` | db port only | `referenced_security_group_id = sg-app` |

There is no `0.0.0.0/0` ingress anywhere except link 1, which is what an
internet-facing load balancer is for. `sg-db` has no egress rule at all, and
the database subnets have no default route, so the database can neither be
reached from the internet nor reach it.

There is also no port 22 rule anywhere and no SSH key pair. Operators reach the
instances through SSM Session Manager, which needs no inbound rule. The
instances' one outbound rule is 443, for AWS APIs and package mirrors.

**Why the rules live where they do.** A rule and its counterpart would make the
`alb` and `compute` modules reference each other, which Terraform rejects as a
cycle. So each module owns both halves of the link that *arrives* at it: the
compute module creates its own ingress rule and the matching egress rule on
`sg-alb`, and the database module does the same against `sg-app`. The modules
form a chain, in the same order as the traffic.

## The cost of one demo session

Approximate on-demand rates for `ap-northeast-2`, in USD. Verify against the
[AWS Pricing Calculator](https://calculator.aws/) before trusting them: these
are from the published price list at the time of writing and AWS changes prices.

| Resource | Rate | dev | prod |
| --- | --- | --- | --- |
| NAT Gateway | 0.059 / hour each, plus 0.059 / GB processed | 1 → 0.059 / h | 2 → **0.118 / h** |
| Application Load Balancer | 0.0225 / hour, plus LCU | 0.0225 / h | 0.0225 / h |
| EC2 `t4g.micro` | ≈ 0.0106 / hour | 1 → 0.011 / h | 2 → 0.021 / h |
| RDS `db.t4g.micro` | ≈ 0.026 / hour single-AZ | 0.026 / h | Multi-AZ ≈ 0.052 / h |
| EBS gp3, 8 GiB root | 0.092 / GiB-month | ≈ 0.001 / h | ≈ 0.002 / h |
| RDS gp3 storage, 20 GiB | 0.131 / GiB-month | ≈ 0.004 / h | ≈ 0.004 / h |
| S3 state, DynamoDB locks | per-request, a few writes a day | ≈ 0 | ≈ 0 |
| **Total** | | **≈ 0.12 / hour** | **≈ 0.22 / hour** |

So a two-hour dev demo is roughly **USD 0.25**, and a dev environment left
running for a month is roughly **USD 88**. The single largest line is the NAT
Gateway, which is why `envs/dev` runs one and `envs/prod` runs two.

**Measured cost of my first demo session: `__________`**
(Cost Explorer, filtered to the `Environment = dev` tag, the day after the
first apply. Cost Explorer lags by up to 24 hours.)

Two things worth knowing about the free tier: the NAT Gateway and the
Application Load Balancer have **never** been in it, so this architecture costs
money on a brand new account from the first minute. And accounts opened from
mid-2025 get a credit-based free plan rather than the old 12-month per-service
allowances, so the EC2 and RDS hours above may be billed rather than waived.

### Turning it off

```sh
make destroy ENV=dev            # the whole environment
make park ENV=dev               # Auto Scaling group to zero, everything else stays
```

`make park` only stops the EC2 charge. The NAT Gateway, the load balancer and
the database are billed per hour whether or not anything is talking to them,
which is most of the bill, so `destroy` is the real answer. Prod refuses to
destroy without `CONFIRM=yes`, and its ALB and database also carry
`deletion_protection`, which has to be turned off and applied first.

After a destroy, two things survive on purpose: the Secrets Manager secret
holding the RDS master password, which AWS keeps for a recovery window, and the
bootstrap bucket and lock table, which carry `prevent_destroy`.

## CI

| Workflow | Trigger | Needs AWS | What it proves |
| --- | --- | --- | --- |
| `validate` | every push and PR | no | `fmt -check -recursive`, `init -backend=false`, `validate` on all three root configurations, `tflint` |
| `security` | push, PR, weekly | no | Checkov over every module and environment |
| `plan` | pull requests | yes, OIDC | the plan for `envs/dev` and `envs/prod`, summarised in one PR comment that updates in place |
| `drift` | daily at 18:00 UTC | yes, OIDC | the deployed infrastructure still matches `main` |

`validate` and `security` need no credentials at all, so they work on a fork,
on a branch, and in an account that does not exist yet. That is deliberate: the
checks that must always be green are the ones that depend on nothing.

### Authentication is OIDC, not access keys

There is no `AWS_ACCESS_KEY_ID` in this repository and no key to rotate. The
workflow requests a short-lived OIDC token from GitHub, AWS validates it
against the identity provider created in `bootstrap/`, and
`sts:AssumeRoleWithWebIdentity` returns credentials that expire in an hour.

The entire authorisation boundary is two conditions on the role's trust policy:
`aud` pins the audience to `sts.amazonaws.com`, and `sub` pins the exact
repository and event with `StringEquals` against an explicit list. A
`StringLike` wildcard in that `sub` condition is the single most common way to
turn this pattern into "any repository on GitHub may assume this role". The
policy is in [`bootstrap/oidc.tf`](bootstrap/oidc.tf), with a reference copy at
[`bootstrap/github-actions-trust-policy.json`](bootstrap/github-actions-trust-policy.json).

The plan role is read-only, enumerated service by service, rather than the
AWS-managed `ReadOnlyAccess` policy — which also grants `s3:GetObject` across
the whole account and would let anyone who can open a pull request read every
object in it. Its state access is scoped to the `envs/*` prefix, and its lock
access is scoped with a `dynamodb:LeadingKeys` condition so it cannot delete an
unrelated lock and let two applies run against the same state.

An apply role exists in `bootstrap/` but is off by default. Scoping its IAM
permissions to resource ARNs under the project prefix is **not** enough on its
own: a role that can create a role and write an inline policy on it can grant
itself anything, pass that role to EC2 and read the credentials off the
instance. Two conditions close that path, and both are in
[`bootstrap/oidc.tf`](bootstrap/oidc.tf):

- every role it creates must carry the `<project>-workload-boundary`
  permissions boundary, which it cannot remove or rewrite. A boundary is a
  ceiling, so an inline policy granting `"*"` still yields only what the
  boundary allows. The ceiling is the SSM agent channel, the SSM API calls the
  agent itself makes, telemetry, and configuration reads under the project's
  own parameter path — and it explicitly denies `iam:*`, `sts:AssumeRole`,
  `ssm:SendCommand`, `ssm:StartSession` and any read of the state bucket. The
  denies matter: `ssm:*` in a ceiling would let one compromised instance run a
  command on every other managed instance in the account. The same reasoning
  keeps `secretsmanager:GetSecretValue` out of the ceiling and explicitly
  denied — one boundary is shared by both environments, so a pattern matching
  every RDS-managed secret would put the production database credential inside
  dev's ceiling. When an application does need the credential, the fix is one
  boundary per environment naming that environment's `master_user_secret_arn`.
- `iam:AttachRolePolicy` is restricted by an `iam:PolicyARN` condition to the
  two AWS-managed policies this stack actually uses. Without it the role could
  attach `AdministratorAccess` to a role it had just created.

Turn the apply role on only once the workflow that uses it is gated by an
environment protection rule with a required reviewer, and pass
`permissions_boundary_arn` from the bootstrap output into each environment so
that the workload roles are created with the boundary attached.

### Drift detection, and what exit code 2 means

`terraform plan -detailed-exitcode` returns three distinct exit codes instead
of the usual two:

| Code | Meaning | In the drift job |
| --- | --- | --- |
| 0 | the plan is empty; reality matches the configuration | pass |
| 1 | the plan failed: credentials, network, bad HCL | fail, but this is a broken job, not drift |
| 2 | the plan is **not empty**: there are changes to make | **fail** — this is real drift |

Without `-detailed-exitcode`, a plan that finds changes still exits 0, and a
scheduled job built on it passes while the infrastructure is wrong.

On a pull request, exit code 2 is the normal answer — the whole point is that
the branch changes something — so `plan.yml` captures the code and only treats
1 as a failure. On the daily schedule the repository has not changed, so a
non-empty plan can only mean the live infrastructure no longer matches: someone
edited a security group in the console during an incident, or a resource was
deleted by hand. `drift.yml` fails on 2 and opens a `drift`-labelled issue.

Neither the drift issue nor the pull request comment contains the plan body.
Both are world-readable on a public repository, and a plan names subnet CIDRs,
security group IDs, ARNs and the account ID. The PR comment carries the
add/change/destroy counts and the list of affected resource *addresses*; the
full plan stays in the job log, which is access-controlled.

`-refresh-only` is deliberately not used: it reports changed attributes but not
a resource that was deleted outright.

## Static scanning, and the suppressions

Checkov runs over every module and environment and the job fails on a finding.
Every third-party action in `.github/workflows/` is pinned to a commit SHA
with the tag in a trailing comment, and Dependabot updates the pins as
reviewable pull requests. A tag or a branch is a mutable ref: `@master` on a
scanner action means whatever that branch points at on the day the workflow
runs executes inside a job holding `security-events: write`.

Suppressions are inline `checkov:skip=<id>: <reason>` comments next to the
resource, not a skip list in the workflow — a suppression belongs where the
decision was made, where a reviewer reads it. Most of them are one of three
arguments:

- **dev is deliberately the cheap configuration.** Multi-AZ, deletion
  protection, Performance Insights, Enhanced Monitoring and log exports are all
  on in `envs/prod` and off in `envs/dev`. Checkov evaluates the module body and
  cannot see which caller it is reading.
- **a customer-managed KMS key costs about USD 1 per month** per key, which is a
  visible fraction of a demo account's bill. Encryption is on everywhere; it
  uses AWS-managed keys. Every one of these is a variable away from a CMK.
- **AWS requires `"*"` for `Describe` and `List` actions.** Every action in the
  plan role that *can* be scoped is: state to the state bucket, locks to the
  lock table, SSM reads to the public AMI parameter path.

Current result, run locally against this tree:

```
terraform scan results:
Passed checks: 220, Failed checks: 0, Skipped checks: 33
```

## What still blocks a first apply

Nothing in this repository has touched an AWS account. In order:

1. **The AWS account.** It does not exist yet. The credentials currently
   configured on the author's machine belong to a different account and were
   deliberately not used.
2. **`bootstrap/` has to be applied first**, from a local shell with
   administrator credentials in the new account. Nothing else can initialise
   its backend until that is done.
3. **Three GitHub repository variables**, from `terraform output
   github_repository_variables` in `bootstrap/`, set under
   *Settings → Secrets and variables → Actions → Variables*:
   `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_LOCK_TABLE`. **The `plan` and
   `drift` workflows fail until these are set**, with an explicit error message
   rather than a credentials exception. The `validate` and `security`
   workflows are unaffected.
4. **`backend.hcl` in each environment**, copied from `backend.hcl.example` and
   filled in. It is gitignored because it names a real bucket in a real account.
5. **An ACM certificate** for `envs/prod`. Without `certificate_arn` the load
   balancer serves plain HTTP, which this repository documents as acceptable
   for a demo and not for production.
6. **A service quota check**, if the account is brand new: the default EIP
   quota is 5 per region and `envs/prod` wants 2 for its NAT Gateways.
7. **`permissions_boundary_arn`**, but only if CI is going to apply. A human
   applying with administrator credentials does not need it. The CI apply role
   can only create roles that carry the boundary, so leaving it null and
   enabling the apply role would fail with an `AccessDenied` on `iam:CreateRole`.
8. **`apply` is still a human command.** There is no apply workflow, on purpose.
   The apply role in `bootstrap/` is off by default and should stay off until an
   environment protection rule with a required reviewer gates it.

## What I would do differently in production

Honest gaps, not a wish list:

- **No WAF in front of the load balancer.** AWS WAF is about USD 5 per web ACL
  per month plus per-request charges, which is more than the rest of this stack
  costs. In production it goes in, with the managed rule groups for common
  exploits and a rate-based rule.
- **TLS terminates at the ALB and the hop to the instances is plain HTTP.** It
  crosses only private subnets restricted by security group, but "inside the
  VPC" is not a trust boundary. End-to-end TLS, or a service mesh if the number
  of services justifies one.
- **No VPC endpoints.** The instances reach AWS APIs through the NAT Gateway.
  Interface endpoints for SSM, ECR and CloudWatch Logs would remove that
  dependency and keep the traffic off the public internet, but each endpoint is
  billed per hour per AZ, which on a demo account costs more than the NAT
  Gateway it replaces. At production traffic volumes the arithmetic inverts.
- **EC2 and an Auto Scaling group, where most workloads today want ECS Fargate
  or EKS.** The three-tier VPC with instances is the shape this exercise asks
  for and the shape that makes the security group chain legible. For real work
  I would not be patching AMIs by hand.
- **One account for everything.** Dev and prod belong in separate accounts under
  an Organization, with SCPs, rather than separated by a CIDR range and a
  directory name. Two state keys in one bucket means a sufficiently wrong
  `-backend-config` can point dev at prod's state.
- **No alarms and no dashboards.** Flow Logs and metrics are switched on in
  prod, but nothing is watching them. Production needs CloudWatch alarms on ALB
  5xx, target health, RDS CPU, storage and connections, with somewhere for them
  to page.
- **Nothing restores the backups.** Seven days of RDS backups is not a recovery
  plan until a restore has been performed and timed.
- **No cost guardrails.** An AWS Budget with an alert, and `infracost` on pull
  requests so the cost of a change is visible in review rather than in the bill.
- **State locking via DynamoDB.** Terraform 1.10 added native S3 locking with
  `use_lockfile`, which removes the table entirely. The table is kept here
  because it still works with every Terraform version a reviewer is likely to
  have.
