resource "oci_identity_api_key" "admin" {
  count = var.admin_api_signing_key == null ? 0 : 1

  user_id   = var.admin_api_signing_key.user_ocid
  key_value = file(pathexpand(var.admin_api_signing_key.public_key_path))

  lifecycle {
    prevent_destroy = true
  }
}
