# Openflow CI chain proof (throwaway): Terraform runtime URL feeds NiFi Hub CD. Run 1.
terraform {
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.24"
    }
  }
}

# Authentication comes from the environment set by snowflakedb/snowflake-actions
# with use-oidc.
provider "snowflake" {
  organization_name = "SFSEEUROPE"
  account_name      = "DCHAFFELSON_AZ1"
  role              = "OF_CI_PROOF_RL"
}

# Reuses the EAI and execute-as grants already created by the proof stack.
resource "snowflake_openflow_runtime" "chain" {
  database                     = "OF_CI_PROOF_DB"
  schema                       = "PUBLIC"
  name                         = "OF_CI_CHAIN_RUNTIME"
  deployment                   = "AZ1_GEN2_DEPLOYMENT"
  node_type                    = "SMALL"
  min_nodes                    = 1
  max_nodes                    = 1
  execute_as_role              = "OF_CI_PROOF_EXEC_RL"
  external_access_integrations = ["OF_CI_PROOF_EAI"]
  display_name                 = "OF_CI_CHAIN_RUNTIME"
  comment                      = "CI chain proof. Throwaway."

  timeouts {
    create = "30m"
    delete = "30m"
  }
}

output "runtime_server_url" {
  value = one(snowflake_openflow_runtime.chain.describe_output).server_url
}
