# Openflow CI auth proof (throwaway). Run 7: explicit USAGE on runtime.
terraform {
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.24"
    }
  }
}

# Authentication comes from the environment set by snowflakedb/snowflake-actions
# with use-oidc: SNOWFLAKE_AUTHENTICATOR=WORKLOAD_IDENTITY,
# SNOWFLAKE_WORKLOAD_IDENTITY_PROVIDER=OIDC and SNOWFLAKE_TOKEN.
provider "snowflake" {
  organization_name = var.organization_name
  account_name      = var.account_name
  role              = var.role

  preview_features_enabled = ["snowflake_external_access_integration_resource"]
}

variable "organization_name" {
  type    = string
  default = "SFSEEUROPE"
}

variable "account_name" {
  type    = string
  default = "DCHAFFELSON_AZ1"
}

variable "role" {
  type    = string
  default = "OF_CI_PROOF_RL"
}

locals {
  database = "OF_CI_PROOF_DB"
  schema   = "PUBLIC"
}

resource "snowflake_network_rule" "egress" {
  name       = "OF_CI_PROOF_EGRESS_NR"
  database   = local.database
  schema     = local.schema
  type       = "HOST_PORT"
  mode       = "EGRESS"
  value_list = ["example.com:443"]
  comment    = "WIF CI auth proof. Throwaway."
}

resource "snowflake_external_access_integration" "egress" {
  name                  = "OF_CI_PROOF_EAI"
  enabled               = true
  allowed_network_rules = [snowflake_network_rule.egress.fully_qualified_name]
  comment               = "WIF CI auth proof. Throwaway."
}

resource "snowflake_grant_privileges_to_account_role" "eai_usage" {
  account_role_name = "OF_CI_PROOF_EXEC_RL"
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "INTEGRATION"
    object_name = snowflake_external_access_integration.egress.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "exec_db_usage" {
  account_role_name = "OF_CI_PROOF_EXEC_RL"
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "DATABASE"
    object_name = local.database
  }
}

resource "snowflake_grant_privileges_to_account_role" "exec_schema_usage" {
  account_role_name = "OF_CI_PROOF_EXEC_RL"
  privileges        = ["USAGE"]
  on_schema {
    schema_name = "\"${local.database}\".\"${local.schema}\""
  }
}

resource "snowflake_openflow_runtime" "proof" {
  depends_on = [
    snowflake_grant_privileges_to_account_role.eai_usage,
    snowflake_grant_privileges_to_account_role.exec_db_usage,
    snowflake_grant_privileges_to_account_role.exec_schema_usage,
  ]
  database                     = local.database
  schema                       = local.schema
  name                         = "OF_CI_PROOF_RUNTIME"
  deployment                   = "AZ1_GEN2_DEPLOYMENT"
  node_type                    = "SMALL"
  min_nodes                    = 1
  max_nodes                    = 1
  execute_as_role              = "OF_CI_PROOF_EXEC_RL"
  external_access_integrations = [snowflake_external_access_integration.egress.name]
  display_name                 = "OF_CI_PROOF_RUNTIME"
  comment                      = "WIF CI auth proof. Throwaway."

  timeouts {
    create = "30m"
    delete = "30m"
  }
}

output "runtime_server_url" {
  value = one(snowflake_openflow_runtime.proof.describe_output).server_url
}
