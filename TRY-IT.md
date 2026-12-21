# Try it yourself: Terraform against AWS APIs with no AWS account

This walk-through runs the core ideas of the pipeline on your own machine in about 10 minutes, with no AWS account and no AWS spend. You get:

1. The free [AWS Emulator](https://github.com/aws/aws-emulator) in Docker.
2. A Terraform stack that builds 17 resources: a VPC, a KMS key, Aurora PostgreSQL, DynamoDB, S3, a write-only secret and a log group.
3. A policy gate that refuses a plan to delete protected resources.
4. A drift check that names a change made outside Terraform.

The files are in [`try-it/`](try-it/). They are written for this guide and are not the lab's code, which stays private.

Tested on 2026-12-21 on macOS (Apple silicon) with AWS Emulator v1.0.1352, Terraform 1.17.3, AWS provider 6.75.0 and conftest 0.71.1: every step below passed, and the stack built in 78 seconds. The emulator ships several releases a day, so expect the details to move.

![A terminal on a laptop running this guide: start the emulator, plan, pass the gate, apply, see the gate refuse a VPC change, catch drift, destroy](images/try-it-local.gif)

## What you need

![What runs on the machine: Terraform, conftest and the AWS CLI on the command line, the AWS Emulator in Docker on 127.0.0.1, and no path to real AWS](images/local-setup.png)

| Tool | Why | Install (macOS) |
|---|---|---|
| Docker | Runs the emulator. It runs natively only on Linux | Docker Desktop |
| AWS CLI v2 | Checks what Terraform built | `brew install awscli` |
| Terraform 1.11 or later | Write-only secret arguments need 1.11 | `brew install hashicorp/tap/terraform` |
| conftest | Runs the policy gate | `brew install conftest` |
| jq | Reads plan JSON in the drift check | `brew install jq` |

On Linux, install the same tools with your package manager. On Windows, use WSL 2.

## 1. Start the emulator

```bash
cd try-it
./emulator.sh up       # builds the image from AWS's latest package (about 20 s), starts it, waits for health
source ./env.sh        # points the AWS CLI and Terraform at the emulator, and removes real AWS credentials
aws sts get-caller-identity --query Account --output text
```

The last command must print `000000000000`, the emulator's account. If it prints anything else, your commands are reaching real AWS: stop and open a new shell.

- The emulator listens on `127.0.0.1:9297` only, over TLS with a certificate made for this run. Nothing turns certificate checks off.
- `emulator.sh` starts it with telemetry off.
- To use another port, run `PORT=9400 ./emulator.sh up`.

## 2. Build the stack

```bash
terraform init
terraform plan -out=plan.bin
terraform show -json plan.bin > plan.json
conftest test --policy policy plan.json      # the gate: 0 failures
terraform apply plan.bin                     # applies exactly the plan the gate checked
```

The build takes about a minute and a half. Then check what was built with the AWS CLI. These are the same commands you would run against AWS:

```bash
aws rds describe-db-clusters --db-cluster-identifier try-aurora --query 'DBClusters[0].[Status,Engine,StorageEncrypted]' --output text
aws dynamodb describe-continuous-backups --table-name try-items \
  --query 'ContinuousBackupsDescription.PointInTimeRecoveryDescription.PointInTimeRecoveryStatus' --output text
aws s3api get-bucket-versioning --bucket try-data-bucket --query Status --output text
terraform plan -detailed-exitcode            # exit 0: the code describes exactly what exists
```

Expected output: `available aurora-postgresql True`, `ENABLED`, `Enabled`, then exit code 0.

The secret's value is generated at apply time and written write-only, so it never appears in plan or state. `terraform state pull | grep secret_string` shows only an empty value.

## 3. Watch the policy gate refuse a dangerous change

Move the VPC to another range. That replaces the VPC and its subnets:

```bash
terraform plan -var vpc_cidr=10.40.0.0/16 -out=plan.bin
terraform show -json plan.bin > plan.json
conftest test --policy policy plan.json
```

```text
FAIL - plan.json - main - plan would delete protected aws_subnet (aws_subnet.private[0])
FAIL - plan.json - main - plan would delete protected aws_subnet (aws_subnet.private[1])
FAIL - plan.json - main - plan would delete protected aws_vpc (aws_vpc.main)
```

conftest exits with 1. In a pipeline, that exit stops the job before `terraform apply`. The rules are in [`try-it/policy/gate.rego`](try-it/policy/gate.rego): 8 protected resource types, plus a rule that refuses secret values in plan or state.

## 4. Catch drift

First, record a baseline. On its first read-back, the emulator returns a few values Terraform did not store, such as empty `tags = {}`. `-refresh-only` saves that into state without changing anything, so later checks show only real changes:

```bash
terraform apply -refresh-only -auto-approve
```

Do this only right after a clean apply, because it accepts whatever drift is there. Then define a check that lists the resources changed outside Terraform:

```bash
drift() {
  terraform plan -refresh-only -out=drift.bin >/dev/null &&
  terraform show -json drift.bin | jq -r '[.resource_drift[]?.address] | if length == 0 then "no drift" else "drift: " + join(", ") end'
}
drift                                       # no drift
```

The check reads `resource_drift` from the plan JSON, not the exit code. A refresh-only plan can exit 2 with nothing that matters in it.

Now change something by hand, as someone with console access might:

```bash
aws logs put-retention-policy --log-group-name /try/app --retention-in-days 1
drift                                       # drift: aws_cloudwatch_log_group.app
terraform apply -auto-approve               # puts the code's 30 days back
drift                                       # no drift
```

The pipeline runs this check daily per environment, and opens a GitHub issue that names the resource.

## 5. Clean up

```bash
terraform destroy -auto-approve
./emulator.sh down     # stops the emulator; it keeps state in memory only, so everything is gone
rm -rf .terraform terraform.tfstate* plan.* drift.bin   # optional: local Terraform files
```

## What this does and does not prove

The emulator answers the same API calls as AWS, so Terraform, the AWS CLI and SDKs run unchanged. It proves that your code, your module wiring, your plan-time policies and your drift handling work, quickly and for free.

It does not prove these:

- **Permissions.** The emulator accepts any request signed with its own keys. IAM policies, permissions boundaries, bucket and key policies, SCPs and OIDC trust are not enforced.
- **Cost, quotas and timing.** Aurora is ready in seconds here; on AWS it takes minutes.
- **Reaching the database.** Aurora reports a writer endpoint, but it sits inside the container, and this setup does not publish it to your machine.
- **Every service and behaviour.** Coverage grows with each release. Check the operations you rely on, and report gaps at [aws/aws-emulator](https://github.com/aws/aws-emulator/issues).

Two emulator issues are worked around in `main.tf`, with comments next to each:

- **S3 bucket tags.** Provider 6.23 and later reads bucket tags through S3 Control, which cannot reach a local endpoint (aws/aws-emulator#56). The buckets use a second provider block.
- **Plain RDS instances.** An `aws_db_instance` without `db_name` fails on recent releases, because the provider sends an empty database name and the emulator rejects it (aws/aws-emulator#738). The stack uses Aurora, which is not affected.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| An error that looks like a bug in your Terraform | An old emulator image. `emulator.sh up` always rebuilds from the latest release; if you built your own image, rebuild it with `docker build --pull --no-cache` |
| `aws sts get-caller-identity` shows a real account | `env.sh` was not sourced in this shell, or a credential variable was set after it. Open a new shell and `source ./env.sh` again |
| `connection refused` | The emulator is not running, or it was started on another port. Run `docker ps` |
| Everything is gone after a restart | Expected. The emulator keeps state in memory only. Delete `terraform.tfstate` and apply again |
