terraform {
  required_version = "~> 1.17.0"

  backend "pg" {
    conn_str    = "postgres:///atlantis"
    schema_name = "oracle_k3s_lab"
  }

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 9.0"
    }
  }
}
