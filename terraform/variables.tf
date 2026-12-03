variable "admin_api_signing_key" {
  description = "Optional API signing public key for an existing tenancy administrator."
  type = object({
    user_ocid       = string
    public_key_path = string
  })
  default = null

  validation {
    condition = var.admin_api_signing_key == null ? true : (
      startswith(var.admin_api_signing_key.user_ocid, "ocid1.user.") &&
      can(regex(
        "^-----BEGIN PUBLIC KEY-----\\n[A-Za-z0-9+/=\\r\\n]+\\n-----END PUBLIC KEY-----$",
        trimspace(file(pathexpand(var.admin_api_signing_key.public_key_path))),
      ))
    )
    error_message = "Provide the administrator's OCI user OCID and a public PEM key path."
  }
}

variable "bastion_client_cidr" {
  description = "Public IPv4 address of the administrator's workstation, as a /32."
  type        = string
  sensitive   = true

  validation {
    condition     = can(cidrnetmask(var.bastion_client_cidr)) && endswith(var.bastion_client_cidr, "/32")
    error_message = "Provide a single public IPv4 address with a /32 suffix."
  }
}

variable "compartment_ocid" {
  description = "OCID of an optional existing compartment. The tenancy root is used by default."
  type        = string
  default     = null
}

variable "enable_private_ingress" {
  description = "Create a private NLB for the Istio gateway reached through the lab's Tailscale subnet router."
  type        = bool
  default     = false
}

variable "ingress_node_ports" {
  description = "Istio ingress NodePorts for the public NLB. An empty map disables public ingress."
  type        = map(number)
  default     = {}

  validation {
    condition = (
      alltrue([
        for listener, port in var.ingress_node_ports :
        contains(["http", "https"], listener) && port >= 30000 && port <= 32767 && floor(port) == port
      ]) &&
      length(distinct(values(var.ingress_node_ports))) == length(var.ingress_node_ports)
    )
    error_message = "Use http and/or https with distinct integer Kubernetes NodePorts between 30000 and 32767."
  }
}

variable "oci_auth" {
  description = "Authentication method for the local OCI configuration profile."
  type        = string
  default     = "SecurityToken"

  validation {
    condition     = contains(["APIKey", "SecurityToken"], var.oci_auth)
    error_message = "Use the SecurityToken or APIKey authentication method."
  }
}

variable "oci_profile" {
  description = "OCI profile in the local SDK or CLI configuration file."
  type        = string
  default     = "K3S_LAB"
}

variable "ssh_public_key" {
  description = "OpenSSH public key authorized for the Ubuntu user on the VM."
  type        = string

  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+={0,2}( [^\\r\\n]+)?$", trimspace(var.ssh_public_key)))
    error_message = "Provide a single OpenSSH public key line."
  }
}

variable "tenancy_ocid" {
  description = "OCID of the OCI tenancy with São Paulo as its home region."
  type        = string

  validation {
    condition     = startswith(var.tenancy_ocid, "ocid1.tenancy.")
    error_message = "Provide an OCI tenancy OCID."
  }
}

variable "ubuntu_image_ocid" {
  description = "Optional Ubuntu ARM64 platform image OCID to pin before creating the VM."
  type        = string
  default     = null

  validation {
    condition     = var.ubuntu_image_ocid == null ? true : startswith(var.ubuntu_image_ocid, "ocid1.image.")
    error_message = "Provide an OCI image OCID or leave the value null."
  }
}
