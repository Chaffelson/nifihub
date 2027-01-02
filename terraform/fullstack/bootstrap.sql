-- One-time account setup for the full-stack proof (run once as ACCOUNTADMIN).
-- Everything else, including the infrastructure database, is created by Terraform
-- as OF_FULL_RL. The runtime PAT is created separately (see README).
USE ROLE ACCOUNTADMIN;

CREATE ROLE IF NOT EXISTS OF_FULL_RL COMMENT = 'Full-stack proof: Terraform deploy role';
GRANT CREATE OPENFLOW DEPLOYMENT, CREATE COMPUTE POOL, CREATE INTEGRATION,
      CREATE ROLE, CREATE DATABASE, CREATE WAREHOUSE
  ON ACCOUNT TO ROLE OF_FULL_RL;
GRANT ROLE OF_FULL_RL TO ROLE SYSADMIN;

-- GitHub-hosted runners have no fixed range; a service user with a PAT must have a policy.
CREATE NETWORK POLICY IF NOT EXISTS OF_FULL_SVC_NP
  ALLOWED_IP_LIST = ('0.0.0.0/0')
  COMMENT = 'Full-stack proof: GitHub-hosted runners';

-- GitHub OIDC. Jobs run in the fullstack environment, which sets the subject.
CREATE USER IF NOT EXISTS OF_FULL_SVC
  TYPE = SERVICE
  DEFAULT_ROLE = OF_FULL_RL
  NETWORK_POLICY = OF_FULL_SVC_NP
  WORKLOAD_IDENTITY = (
    TYPE = OIDC
    ISSUER = 'https://token.actions.githubusercontent.com'
    SUBJECT = 'repo:Chaffelson/nifihub:environment:fullstack'
  )
  COMMENT = 'Full-stack proof: CI service user';
GRANT ROLE OF_FULL_RL TO USER OF_FULL_SVC;
