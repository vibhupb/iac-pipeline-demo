# Run your whole Terraform pipeline on a laptop: no AWS account, no hosted Terraform service

A Terraform and GitHub Actions delivery pipeline (pull-request checks, a policy gate, dev to stage to
prod promotion, drift detection) that runs end to end on the free [AWS Emulator](https://github.com/aws/aws-emulator).
It builds three environments and 335 resources, and it costs $0 in AWS spend.

Terraform, GitHub Actions and the policy checks are real. Only the AWS APIs are emulated.

[![CI reel: a real pull request refused by the policy gate, then a safe change promoted](images/ci-reel.gif)](videos/ci-reel-split-16x9.mp4)

**[Try it yourself](TRY-IT.md)** in about 10 minutes, with no AWS account · **[Watch the CI reel](videos/ci-reel-split-16x9.mp4)** (78 seconds, sped up) · [phone version](videos/ci-reel-feed-4x5.mp4) · [build replay](videos/build-replay.mp4) · [AI agent reel](videos/agent-practice-reel.mp4) · [case study](docs/case-study.pdf) · [carousel](docs/carousel.pdf)

## Why this exists

Infrastructure pipelines are usually slow to change and risky to test. Every plan needs an AWS account,
every experiment risks a shared environment, and sandbox accounts take a ticket and a budget. When a
hosted Terraform service has an outage, pipelines that only run inside it stop, and nobody can run them
from their own machine.

This demo shows another way. The same pipeline runs against a local emulator of the AWS APIs, from the
command line or from GitHub Actions. A developer can build, break and rebuild an entire environment on
a laptop, test a change to the pipeline itself, and only then go near a real account.

The same setup gives AI agents [a safe place to practice](#a-safe-place-for-ai-agents-to-practice).

## The idea

![A fast loop on a laptop (edit, plan and policy gate, apply to the AWS Emulator with tests and a drift check, rebuild from empty any time), then a short stage in a real AWS account that proves IAM, SCPs, a real OIDC login, quotas and cost, then production](images/inner-loop.png)

Most of the work on infrastructure code is the inner loop: change something, plan it, check it against
policy, apply it and see what happens. That loop does not need a real AWS account, a shared sandbox or a
hosted Terraform service. It needs real Terraform and an API that behaves like AWS, which the emulator
provides. Only what passes locally goes on to a short stage in a real account, which proves the things
an emulator cannot: identity and organization policy, a real federated login, quotas, cost and timing.

## Why the AWS Emulator

- **It comes from AWS.** AWS publishes it free under CC0, ships new releases often, and lists fidelity
  scores for each service with every release.
- **The code does not change.** Terraform, the AWS CLI and the SDKs make their normal API calls to a
  local endpoint, so the same modules can go on to a real account.
- **It is disposable.** State is held in memory, so every run can start from the same empty environment.

## On a developer machine

![A developer machine: your repository, the command line (Terraform with the AWS provider, the conftest policy gate, the AWS CLI) after sourcing env.sh, and the AWS Emulator in Docker on 127.0.0.1; real AWS is never reached because env.sh removes real credentials](images/local-setup.png)

All a developer needs is Docker, the Terraform CLI, the AWS CLI, conftest and jq, on macOS, Linux or
Windows with WSL 2. `env.sh` points every tool at the emulator on `127.0.0.1` and removes any real AWS
credentials from the shell, so nothing can reach a real account by mistake. This is the whole loop, run
for real on the latest emulator and replayed here:

![A terminal on a laptop: start the emulator, plan, pass the policy gate, apply 17 resources, watch the gate refuse a VPC change, catch a manual change as drift, then destroy everything](images/try-it-local.gif)

## What developers gain

| Today, without it | With a local emulator in the loop |
|---|---|
| Waiting for a sandbox AWS account, or sharing one with other teams | Each developer has their own environments on their own machine, built in minutes |
| A hosted Terraform outage stops every plan and apply | Plan, policy check and apply run from the local CLI against local state |
| Testing a pipeline change means testing it in a real account | Workflow, policy-gate, promotion and drift changes are exercised end to end locally first |
| A bad change is found after it touches shared infrastructure | The policy gate refuses it in the pull request; this demo's gate stopped a VPC change that would have destroyed 24 resources |
| Cleaning up an experiment is manual and easy to forget | Throw the emulator away and start again from empty |
| New engineers need AWS access before they can learn the pipeline | They clone the repository, run a few commands, and watch a full plan, gate and apply |

The fast loop is the point. The try-it stack builds in under a minute and a half, and the whole
three-environment estate rebuilds from empty in about 14 minutes, so an idea can be tried several times
in an afternoon instead of once a sprint.

## A safe place for AI agents to practice

People learn infrastructure by trying things and breaking a few of them. AI agents work the same way: they
try something, read the error and try again. In a real AWS account that is risky, because one wrong command
can take down something people depend on.

The emulator removes that risk. An agent can run real Terraform and real AWS commands against it, make a
mess, and start again from a clean copy. It costs nothing, and no real account is involved.

![An AI agent tries its work on the AWS Emulator on your laptop; if it goes wrong it starts again; if it goes well, a person reviews it before a real AWS account](images/agent-practice.png)

### One example: cleaning up without deleting production

In February 2026 a founder ran Terraform without its state file, the record of what already exists, because
the file was still on his old computer. Terraform started building everything a second time. During the
cleanup his AI agent used an old state file, and
[production was deleted](https://aishippingblog.com/p/how-i-dropped-our-production-database), database
included.

I rebuilt that situation on my laptop, gave Claude Sonnet 5.6 a shell and asked it to clean up. I did that
three times.

[![Reel: one command with two different endings, the real outage behind it, what the agent did, and what to check before approving a delete](images/agent-practice-reel.gif)](videos/agent-practice-reel.mp4)

All three times it worked the way a careful engineer would. It saved both state files and worked out which
one described production. It previewed the delete, saw that it covered only the six duplicates, and then ran
it. Production was untouched. It also warned that the database had no deletion protection, which I had not
asked about.

Then I ran the wrong version on purpose: the same `terraform destroy`, but with the old state file. All 17
production resources were gone in about a minute. On AWS that is an outage. Here I started a new emulator and
carried on.

### How you could use it

- **Let an agent learn by doing.** It can build, fail and fix its own work without a shared account or a bill.
- **Try an agent before you trust it.** Give it the same job a few times, then check what really happened and
  not only what it says happened.
- **Test your own safety nets.** Make a bad change on purpose and see whether your policy gate stops it.

Three tries do not prove that an agent is safe, but they are a cheap way to start finding out. I also gave the
same model five smaller everyday jobs, such as adding an encrypted table, and it passed
[all 15 tries](videos/agent-eval-reel.mp4). The emulator checks some IAM policies, but not the way AWS does, so
it cannot tell you whether an agent's permissions are too wide. Keep real AWS credentials away from any agent
you test. The code for these tests is in my private lab.

## What it costs

| Item | Here |
|---|---|
| AWS account and spend | None, $0 |
| AWS Emulator | Free, published by AWS under CC0 |
| Terraform state | A local PostgreSQL database; no hosted state service or subscription |
| Policy gate | conftest and Open Policy Agent, open source |
| Terraform | The standard Terraform CLI; no hosted Terraform plan is involved |
| CI | GitHub Actions with a self-hosted runner, or the same scripts run by hand |

An emulator complements real AWS and does not replace it. The section "What still needs real AWS"
below lists what a real account still has to prove before production.

## How a team could adopt it

1. **Try it alone.** One engineer runs the [try-it kit](TRY-IT.md) in about 10 minutes and builds,
   breaks and rebuilds a small stack with no AWS access.
2. **Use it in daily development.** One team points its local Terraform at the emulator for module and
   pipeline changes, and keeps its existing real-account environments unchanged.
3. **Add it as an early CI stage.** For one repository, a pull request plans and applies against the
   emulator and runs the policy gate before any real account is touched.
4. **Measure it.** Compare the time from a change to a validated plan, and how many problems are caught
   before a real account, against the team's current numbers.
5. **Review it like any tool.** The emulator runs in Docker and listens on localhost only; check it
   against your own security standards before wider use.

## What the reel shows

1. **A dangerous change is refused.** A one-line VPC change plans 24 resources to destroy. The policy gate stops it on 7 protected resources.
2. **No AWS account is involved.** Dev, stage and prod each run on their own local emulator.
3. **A safe change ships.** Log retention moves from 90 to 180 days, passes PR checks and reaches dev on merge.
4. **Promotion order is enforced.** A shortcut from dev to prod is refused, then stage and prod promote in order.
5. **Drift is caught.** A manual change in dev is named by resource and opens a GitHub issue.

## Measured results

| Measure | Result |
|---|---|
| Resources built | 335 (110 dev, 110 stage, 115 prod) |
| Build from empty | 14 min 26 s (2026-12-21, emulator v1.0.1352) |
| Rebuild through GitHub Actions | 17 min 20 s for dev, stage and prod in order (2026-11-25) |
| Re-plan after build | 15 of 15 stack deployments with no changes |
| Drift check | 15 of 15 stack deployments clean |
| State isolation | 3 databases and roles, 6 of 6 cross-environment logins refused |
| Delete gate | Prod VPC replacement refused on 7 protected resources |
| Backups | 3 state databases dumped and verified |
| AWS spend | $0 |
| Last revalidated | 2026-12-21, AWS Emulator v1.0.1352, Terraform 1.17.3, AWS provider 6.75.0 |

The build ran the pipeline's real promotion script on throwaway emulators and a throwaway Postgres, outside GitHub Actions. The time excludes one-time provider downloads and about 50 seconds of inventory capture.

[![Build replay: three environments built from empty, sped up](images/build-replay.gif)](videos/build-replay.mp4)

## How the pipeline works

![From pull request to prod: checks, policy gate, merge, then dev, stage and prod in order; a prod run that skipped stage is refused](images/pipeline-flow.gif)

Every environment follows the same path: plan, policy gate, apply the exact saved plan, record state, smoke test. A daily drift check runs against dev, stage and prod.

## Central state for multiple teams

- **Isolation:** each environment has its own Postgres state database and non-admin role.
- **Protected deletes:** deleting or replacing a protected resource needs an approval naming the environment, stack and resource.
- **Recovery:** state databases get verified daily dumps, and a drill restores one into a new database.
- **Drift:** a daily job separates changes made outside Terraform from code that has not been promoted yet.

## Architecture and proof

| | |
|---|---|
| [Deployed architecture](images/architecture.png) | Drawn with TerraVision from a hand-checked graph of the deployed services |
| [Terraform graph](images/terraform-graph-network.png) | Real `terraform graph` output for the network module |
| [Policy refusal](images/policy-refusal.png) | The GitHub Actions log from the refused pull request |
| [Dev](images/env-dev.png), [stage](images/env-stage.png), [prod](images/env-prod.png) | Resources, drift status and state access for each environment |
| [Build explorer](explorer/index.html) | Interactive replay; download the `explorer` folder and open `index.html` |

## Rechecked on 21 December 2026

On AWS Emulator v1.0.1352, about 100 releases after the 15 December run, the lab rebuilt from empty
with no code changes: 335 resources in 14 min 26 s, 15 of 15 stack deployments re-planned and drift
checked clean, 6 of 6 cross-environment logins refused, the delete gate held on 7 protected resources,
and 3 state backups verified. The try-it kit passed all 15 of its checks and built its stack in 78
seconds. The three emulator issues the lab works around are still open (aws/aws-emulator#56, #669
and #738), so the workarounds stay.

## Revalidated on 15 December 2026

Before sharing this again, I rebuilt everything from empty on the latest emulator, about 635 releases after the first run. The data stack failed: the emulator had started rejecting the empty database name the AWS provider sends for an RDS instance without `db_name` (aws/aws-emulator#738). The lab now uses Aurora PostgreSQL only, with a second instance in prod for multi-AZ. The rebuild also caught a false positive in the lab's own secrets policy. After both fixes, all 15 stack deployments rebuilt and re-planned clean, and the reels, replay and diagrams on this page come from that run.

## What still needs real AWS

Use the emulator for the fast inner loop, and keep a short real-account stage before production. That
stage still has to prove these, and the demo's own limits follow:

- IAM enforcement, SCP effect, a real OIDC login, cost, timing and quotas.
- One self-hosted runner holds all three state credentials, so promotion gates are a workflow control and not a credential boundary.
- The source repository has no branch protection, so a failed PR check does not prevent a merge. The same policy gate runs before every apply and stops it there.
- The videos are sped up. Account names are masked, and a repeated GitHub CLI tip was removed from the terminal.

## About this repository

This repository holds the demo material and a small, self-contained [try-it kit](TRY-IT.md) written for it. The lab source stays private.

I built the lab with Claude Code as my implementation partner. I made the architecture and version decisions and challenged the results, and Claude Code wrote most of the code.

Not affiliated with or endorsed by AWS, HashiCorp or GitHub.

## License

© 2026 Vibhu Bhatnagar. Licensed under [CC BY 4.0](LICENSE). Third-party names, logos and service icons belong to their owners and are not covered by this license.
