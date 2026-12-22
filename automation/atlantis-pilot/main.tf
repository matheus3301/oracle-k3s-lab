terraform {
  required_version = "~> 1.17.0"

  backend "pg" {
    conn_str    = "postgres:///atlantis_pilot"
    schema_name = "oracle_k3s_pilot"
  }
}

resource "terraform_data" "pilot" {
  input = "atlantis-pilot"
}
