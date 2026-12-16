# A small policy gate in the style of the lab's: run it on every plan, before any apply.
#   terraform show -json plan.bin > plan.json && conftest test --policy policy plan.json
package main

import rego.v1

# Stateful or foundational resources: deleting or replacing one must be refused by default.
protected := {
	"aws_vpc", "aws_subnet", "aws_kms_key", "aws_rds_cluster", "aws_rds_cluster_instance",
	"aws_dynamodb_table", "aws_s3_bucket", "aws_secretsmanager_secret",
}

deny contains msg if {
	some rc in input.resource_changes
	protected[rc.type]
	"delete" in rc.change.actions
	msg := sprintf("plan would delete protected %s (%s)", [rc.type, rc.address])
}

# Secrets are written write-only (secret_string_wo), so a value never lands in plan or state.
# An empty string is not a value: an existing write-only secret reads back as "".
deny contains msg if {
	some rc in input.resource_changes
	rc.type == "aws_secretsmanager_secret_version"
	some attr in {"secret_string", "secret_binary"}
	plain_value(rc, attr)
	msg := sprintf("%s: plain %s lands in state; use secret_string_wo", [rc.address, attr])
}

plain_value(rc, attr) if {
	v := rc.change.after[attr]
	v != null
	v != ""
}

plain_value(rc, attr) if rc.change.after_unknown[attr] == true
