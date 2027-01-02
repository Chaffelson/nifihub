# Openflow full-stack proof (WI-798 Stage 0): Terraform builds everything up to the
# runtimes and the gen 2 connector; NiFi Hub CD (URL mode) deploys what runs on them.
# Account setup that Terraform cannot do for itself is in bootstrap.sql.
terraform {
  required_version = ">= 1.10"
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.25"
    }
  }

  backend "s3" {
    bucket       = "dch-openflow-tfstate-484577546576"
    key          = "openflow-terraform-proof/fullstack.tfstate"
    region       = "eu-west-2"
    use_lockfile = true
  }
}

# Authentication comes from snowflakedb/snowflake-actions with use-oidc.
provider "snowflake" {
  organization_name = var.organization_name
  account_name      = var.account_name
  role              = var.role

  preview_features_enabled = ["snowflake_external_access_integration_resource"]
}

locals {
  prefix   = "OF_FULL"
  database = "${local.prefix}_DB"
  schema   = "PUBLIC"
  # The Snowflake parameter provider maps schema POSTGRES to parameter contexts matching .*POSTGRES.
  secrets_schema = "POSTGRES"
  jdbc_url       = "jdbc:postgresql://${var.pg_host}:5432/${var.pg_database}?sslmode=require"
  bundle_path    = "postgres"
  bundle_dir     = "${path.module}/.bundle/${local.bundle_path}"
  config_json = templatefile("${path.module}/connector/config.json.tftpl", {
    jdbc_url             = local.jdbc_url
    driver_file          = basename(var.driver_path)
    pg_user              = var.pg_user
    password_secret      = snowflake_secret_with_generic_string.pg_password.fully_qualified_name
    publication          = var.pg_publication
    table_pattern        = var.gen2_table_pattern
    destination_database = snowflake_database.gen2_dest.name
    warehouse            = snowflake_warehouse.ingest.name
  })
  bundle_hash = sha256("${local.config_json}${filesha256(var.driver_path)}")
  stage_ref   = "@\"${local.database}\".\"${local.schema}\".\"${snowflake_stage_internal.bundles.name}\"/${local.bundle_path}/"
}

# --- Databases, warehouse, secrets -------------------------------------------

resource "snowflake_database" "infra" {
  name    = local.database
  comment = "Full-stack proof: Openflow runtimes, connector, secrets"
}

resource "snowflake_schema" "secrets" {
  database = snowflake_database.infra.name
  name     = local.secrets_schema
  comment  = "Secrets read by the Snowflake parameter provider and the gen 2 connector"
}

resource "snowflake_database" "gen1_dest" {
  name    = "${local.prefix}_GEN1_DEST"
  comment = "Full-stack proof: gen 1 Postgres CDC destination"
}

resource "snowflake_database" "gen2_dest" {
  name    = "${local.prefix}_GEN2_DEST"
  comment = "Full-stack proof: gen 2 Postgres CDC destination"
}

resource "snowflake_warehouse" "ingest" {
  name           = "${local.prefix}_WH"
  warehouse_size = "XSMALL"
  auto_suspend   = 60
  auto_resume    = "true"
  comment        = "Full-stack proof: connector merges"
}

resource "snowflake_secret_with_generic_string" "pg_password" {
  database      = snowflake_database.infra.name
  schema        = snowflake_schema.secrets.name
  name          = "POSTGRES_PWD"
  secret_string = var.pg_password
  comment       = "Password for Postgres role ${var.pg_user}"
}

resource "snowflake_secret_with_generic_string" "pg_url" {
  database      = snowflake_database.infra.name
  schema        = snowflake_schema.secrets.name
  name          = "POSTGRES_URL"
  secret_string = local.jdbc_url
  comment       = "JDBC URL of the Postgres source"
}

# --- Execute-as roles and their grants ----------------------------------------

resource "snowflake_account_role" "exec" {
  for_each = toset(["CDC", "FLOWS"])
  name     = "${local.prefix}_${each.key}_EXEC_RL"
  comment  = "Full-stack proof: execute-as role for runtime ${each.key}"
}

resource "snowflake_grant_account_role" "exec_to_deploy" {
  for_each         = snowflake_account_role.exec
  role_name        = each.value.name
  parent_role_name = var.role
}

resource "snowflake_grant_privileges_to_account_role" "exec_infra_db" {
  for_each          = snowflake_account_role.exec
  account_role_name = each.value.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.infra.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "exec_infra_schemas" {
  for_each          = { for pair in setproduct(keys(snowflake_account_role.exec), [local.schema, local.secrets_schema]) : "${pair[0]}-${pair[1]}" => pair }
  account_role_name = snowflake_account_role.exec[each.value[0]].name
  privileges        = ["USAGE"]
  on_schema {
    schema_name = "\"${snowflake_database.infra.name}\".\"${each.value[1]}\""
  }
  depends_on = [snowflake_schema.secrets]
}

resource "snowflake_grant_privileges_to_account_role" "exec_secrets" {
  for_each          = { for pair in setproduct(keys(snowflake_account_role.exec), ["pg_password", "pg_url"]) : "${pair[0]}-${pair[1]}" => pair }
  account_role_name = snowflake_account_role.exec[each.value[0]].name
  privileges        = ["READ"]
  on_schema_object {
    object_type = "SECRET"
    object_name = each.value[1] == "pg_password" ? snowflake_secret_with_generic_string.pg_password.fully_qualified_name : snowflake_secret_with_generic_string.pg_url.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "cdc_warehouse" {
  account_role_name = snowflake_account_role.exec["CDC"].name
  privileges        = ["USAGE", "OPERATE"]
  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.ingest.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "cdc_dest" {
  for_each          = { gen1 = snowflake_database.gen1_dest.name, gen2 = snowflake_database.gen2_dest.name }
  account_role_name = snowflake_account_role.exec["CDC"].name
  privileges        = ["USAGE", "CREATE SCHEMA"]
  on_account_object {
    object_type = "DATABASE"
    object_name = each.value
  }
}

# --- Network egress ------------------------------------------------------------

resource "snowflake_network_rule" "egress" {
  for_each = {
    POSTGRES   = ["${var.pg_host}:5432"]
    GITHUB_API = ["api.github.com:443"]
  }
  name       = "${local.prefix}_${each.key}_NR"
  database   = snowflake_database.infra.name
  schema     = local.schema
  type       = "HOST_PORT"
  mode       = "EGRESS"
  value_list = each.value
  comment    = "Full-stack proof: runtime egress"
}

resource "snowflake_external_access_integration" "runtime" {
  name                  = "${local.prefix}_EAI"
  enabled               = true
  allowed_network_rules = [for rule in snowflake_network_rule.egress : rule.fully_qualified_name]
  comment               = "Full-stack proof: runtime egress"
}

resource "snowflake_grant_privileges_to_account_role" "exec_eai" {
  for_each          = snowflake_account_role.exec
  account_role_name = each.value.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "INTEGRATION"
    object_name = snowflake_external_access_integration.runtime.name
  }
}

# --- Deployment and runtimes ---------------------------------------------------

resource "snowflake_openflow_deployment_snowflake_managed" "this" {
  name         = "${local.prefix}_DEPLOYMENT"
  display_name = "Full-stack proof"
  comment      = "Full-stack proof (WI-798)"

  timeouts {
    create = "60m"
    update = "60m"
    delete = "60m"
  }
}

resource "snowflake_openflow_runtime" "this" {
  for_each = {
    # Postgres CDC needs a single-node runtime.
    CDC   = { min = 1, max = 1 }
    FLOWS = { min = 1, max = var.flows_max_nodes }
  }
  depends_on = [
    snowflake_grant_account_role.exec_to_deploy,
    snowflake_grant_privileges_to_account_role.exec_infra_db,
    snowflake_grant_privileges_to_account_role.exec_infra_schemas,
    snowflake_grant_privileges_to_account_role.exec_eai,
  ]
  database                     = snowflake_database.infra.name
  schema                       = local.schema
  name                         = "${local.prefix}_${each.key}"
  deployment                   = snowflake_openflow_deployment_snowflake_managed.this.name
  node_type                    = "SMALL"
  min_nodes                    = each.value.min
  max_nodes                    = each.value.max
  execute_as_role              = snowflake_account_role.exec[each.key].name
  external_access_integrations = [snowflake_external_access_integration.runtime.name]
  display_name                 = "Full-stack proof ${each.key}"
  comment                      = "Full-stack proof (WI-798)"

  timeouts {
    create = "30m"
    update = "30m"
    delete = "30m"
  }
}

# --- Gen 2 Postgres CDC connector from a bundle --------------------------------

resource "snowflake_stage_internal" "bundles" {
  database = snowflake_database.infra.name
  schema   = local.schema
  name     = "CONNECTOR_BUNDLES"
  comment  = "Gen 2 connector bundles, uploaded by Terraform"
}

# The rendered config.json is written only when the bundle changes, so a fresh runner
# with an unchanged bundle plans nothing.
resource "terraform_data" "bundle" {
  input = local.bundle_hash

  provisioner "local-exec" {
    command     = "mkdir -p \"$DIR\" && printf '%s' \"$CONFIG\" > \"$DIR/config.json\""
    environment = { DIR = local.bundle_dir, CONFIG = local.config_json }
  }
}

resource "snowflake_execute" "upload" {
  for_each = {
    config = abspath("${local.bundle_dir}/config.json")
    driver = abspath(var.driver_path)
  }
  depends_on = [terraform_data.bundle]
  execute    = "PUT 'file://${each.value}' '${local.stage_ref}' AUTO_COMPRESS = FALSE OVERWRITE = TRUE"
  revert     = "REMOVE '${local.stage_ref}${basename(each.value)}'"

  lifecycle {
    replace_triggered_by = [terraform_data.bundle]
  }
}

resource "snowflake_openflow_connector" "gen2_postgres" {
  depends_on = [
    snowflake_execute.upload,
    snowflake_grant_privileges_to_account_role.exec_secrets,
    snowflake_grant_privileges_to_account_role.cdc_warehouse,
    snowflake_grant_privileges_to_account_role.cdc_dest,
  ]
  database     = snowflake_database.infra.name
  schema       = local.schema
  name         = "${local.prefix}_GEN2_POSTGRES"
  runtime      = snowflake_openflow_runtime.this["CDC"].fully_qualified_name
  display_name = "Full-stack proof gen 2 Postgres CDC"
  comment      = "Full-stack proof (WI-798)"

  from {
    stage = snowflake_stage_internal.bundles.fully_qualified_name
    path  = local.bundle_path
  }

  # A changed bundle loads as a new version of the same connector.
  version_trigger = local.bundle_hash

  timeouts {
    create = "45m"
    update = "45m"
    delete = "45m"
  }
}

# --- Outputs for the NiFi Hub CD job --------------------------------------------

output "runtime_urls" {
  description = "NiFi Hub `url:` per runtime (server_url without :443 and the trailing /nifi/)"
  value = {
    for key, rt in snowflake_openflow_runtime.this :
    key => trimsuffix(replace(one(rt.describe_output).server_url, ":443/", "/"), "/nifi/")
  }
}

output "gen2_connector" {
  value = {
    name   = snowflake_openflow_connector.gen2_postgres.fully_qualified_name
    status = one(snowflake_openflow_connector.gen2_postgres.show_output).status
  }
}
