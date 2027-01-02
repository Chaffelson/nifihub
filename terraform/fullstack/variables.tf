variable "organization_name" {
  type    = string
  default = "SFSEEUROPE"
}

variable "account_name" {
  type    = string
  default = "NIFIHUB"
}

variable "role" {
  description = "Deploy role created by bootstrap.sql"
  type        = string
  default     = "OF_FULL_RL"
}

variable "pg_host" {
  description = "Postgres source host"
  type        = string
}

variable "pg_database" {
  type    = string
  default = "postgres"
}

variable "pg_user" {
  description = "Postgres role with LOGIN REPLICATION"
  type        = string
  default     = "openflow_cdc"
}

variable "pg_password" {
  type      = string
  sensitive = true
}

variable "pg_publication" {
  description = "Publication created by the data generator flow"
  type        = string
  default     = "fullstack_publication"
}

variable "gen2_table_pattern" {
  description = "Source tables the gen 2 connector replicates"
  type        = string
  default     = "fullstack\\..*"
}

variable "driver_path" {
  description = "Local path to the PostgreSQL JDBC driver, downloaded by the workflow"
  type        = string
}

variable "flows_max_nodes" {
  description = "Max nodes for the FLOWS runtime (raise to 2 for the NAR scale-out test)"
  type        = number
  default     = 1
}
