terraform {
  required_version = "~> 1.17.0"

  backend "pg" {
    conn_str    = "postgres:///atlantis"
    schema_name = "oracle_atlantis_iam"
  }

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 9.0"
    }
  }
}

variable "tenancy_ocid" {
  description = "OCI tenancy that owns the Atlantis IAM identity."
  type        = string
}

variable "lab_compartment_ocid" {
  description = "OCI compartment containing the lab infrastructure."
  type        = string
}

variable "runner_email" {
  description = "Dedicated contact email for the API-only OCI runner user."
  type        = string
}

variable "runner_public_key_path" {
  description = "Path to the dedicated runner's OCI API signing public key."
  type        = string
}

provider "oci" {
  auth                = "APIKey"
  config_file_profile = "K3S_LAB_ADMIN"
  region              = "sa-saopaulo-1"
}

resource "oci_identity_user" "runner" {
  compartment_id = var.tenancy_ocid
  name           = "oracle-k3s-lab-atlantis-plan"
  email          = var.runner_email
  description    = "Read-only API identity for the private Oracle K3s Lab Atlantis runner."
}

resource "oci_identity_group" "runner" {
  compartment_id = var.tenancy_ocid
  name           = "oracle-k3s-lab-atlantis-plan"
  description    = "Reads the OCI resource families refreshed by the Oracle K3s Lab Terraform plan."
}

resource "oci_identity_user_group_membership" "runner" {
  group_id = oci_identity_group.runner.id
  user_id  = oci_identity_user.runner.id
}

resource "oci_identity_user_capabilities_management" "runner" {
  user_id                      = oci_identity_user.runner.id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_api_key" "runner" {
  user_id   = oci_identity_user.runner.id
  key_value = file(pathexpand(var.runner_public_key_path))
}

locals {
  lab_policy_scope = var.lab_compartment_ocid == var.tenancy_ocid ? "tenancy" : "compartment id ${var.lab_compartment_ocid}"
}

resource "oci_identity_policy" "runner" {
  compartment_id = var.tenancy_ocid
  name           = "oracle-k3s-lab-atlantis-plan"
  description    = "Grants the private Atlantis runner the OCI reads needed for Terraform planning."

  statements = concat(
    [
      for family in ["instance-family", "virtual-network-family", "volume-family", "network-load-balancers", "bastion"] :
      "Allow group id ${oci_identity_group.runner.id} to read ${family} in ${local.lab_policy_scope} where request.region = 'gru'"
    ],
    [
      "Allow group id ${oci_identity_group.runner.id} to use network-security-groups in ${local.lab_policy_scope} where all {request.region = 'gru', request.permission = 'NETWORK_SECURITY_GROUP_LIST_SECURITY_RULES'}",
      "Allow group id ${oci_identity_group.runner.id} to inspect compartments in tenancy",
      "Allow group id ${oci_identity_group.runner.id} to read users in tenancy where request.operation = 'ListApiKeys'"
    ]
  )
}

output "runner_user_ocid" {
  description = "OCI OCID of the read-only Atlantis principal."
  value       = oci_identity_user.runner.id
}

output "runner_fingerprint" {
  description = "Fingerprint of the runner's registered public API signing key."
  value       = oci_identity_api_key.runner.fingerprint
}
