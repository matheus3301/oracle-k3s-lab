resource "oci_core_security_list" "private" {
  #checkov:skip=CKV_OCI_16:Ingress is scoped to the instance NSG and the Bastion endpoint.
  #checkov:skip=CKV_OCI_19:This list has no ingress rules, including any allowance for TCP 22.
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-private-sl"
  freeform_tags  = local.tags

  egress_security_rules {
    description = "Outbound internet for package updates, image pulls, and the tailnet."
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }
}

resource "oci_core_security_list" "public" {
  #checkov:skip=CKV_OCI_16:The public subnet is closed by default; the optional NLB has its own NSG.
  #checkov:skip=CKV_OCI_19:This list has no ingress rules, including any allowance for TCP 22.
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-public-sl"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group" "instance" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-node-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "bastion_ssh" {
  #checkov:skip=CKV_OCI_21:Stateful SSH tracks replies to connections from the Bastion endpoint.
  network_security_group_id = oci_core_network_security_group.instance.id
  description               = "SSH from the private endpoint of the OCI Bastion."
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = format("%s/32", oci_bastion_bastion.bootstrap.private_endpoint_ip_address)
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_network_security_group" "ingress" {
  count = length(var.ingress_node_ports) > 0 ? 1 : 0

  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-nlb-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "listener" {
  #checkov:skip=CKV_OCI_21:Stateful HTTP and HTTPS listeners track replies without a broad response rule.
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.ingress[0].id
  description               = format("Public %s listener.", each.key)
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = "0.0.0.0/0"
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = local.public_listener_ports[each.key]
      max = local.public_listener_ports[each.key]
    }
  }
}

resource "oci_core_network_security_group_security_rule" "to_backend" {
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.ingress[0].id
  description               = format("Forward %s to the Istio gateway NodePort.", each.key)
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = oci_core_network_security_group.instance.id
  destination_type          = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

resource "oci_core_network_security_group_security_rule" "from_ingress" {
  #checkov:skip=CKV_OCI_21:Stateful backend traffic tracks replies to the NLB security group.
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.instance.id
  description               = format("Accept %s from the Network Load Balancer.", each.key)
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = oci_core_network_security_group.ingress[0].id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

resource "oci_core_network_security_group" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-private-nlb-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "private_listener" {
  #checkov:skip=CKV_OCI_21:Stateful HTTP tracks replies to the instance security group.
  for_each = local.private_port_rules

  network_security_group_id = oci_core_network_security_group.private_ingress[0].id
  description               = format("Accept %s from the lab subnet router.", upper(each.key))
  direction                 = "INGRESS"
  protocol                  = each.value.ip_protocol
  source                    = oci_core_network_security_group.instance.id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  dynamic "tcp_options" {
    for_each = each.value.ip_protocol == "6" ? [each.value.port] : []
    content {
      destination_port_range {
        min = tcp_options.value
        max = tcp_options.value
      }
    }
  }

  dynamic "udp_options" {
    for_each = each.value.ip_protocol == "17" ? [each.value.port] : []
    content {
      destination_port_range {
        min = udp_options.value
        max = udp_options.value
      }
    }
  }
}

resource "oci_core_network_security_group_security_rule" "private_to_backend" {
  for_each = local.private_port_rules

  network_security_group_id = oci_core_network_security_group.private_ingress[0].id
  description               = each.key == "http" ? "Forward HTTP to the private Istio gateway NodePort." : format("Forward %s to its private NodePort.", upper(each.key))
  direction                 = "EGRESS"
  protocol                  = each.value.ip_protocol
  destination               = oci_core_network_security_group.instance.id
  destination_type          = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  dynamic "tcp_options" {
    for_each = each.value.ip_protocol == "6" ? [each.value.node_port] : []
    content {
      destination_port_range {
        min = tcp_options.value
        max = tcp_options.value
      }
    }
  }

  dynamic "udp_options" {
    for_each = each.value.ip_protocol == "17" ? [each.value.node_port] : []
    content {
      destination_port_range {
        min = udp_options.value
        max = udp_options.value
      }
    }
  }
}

resource "oci_core_network_security_group_security_rule" "from_private_ingress" {
  #checkov:skip=CKV_OCI_21:Stateful backend traffic tracks replies to the private load balancer.
  for_each = local.private_port_rules

  network_security_group_id = oci_core_network_security_group.instance.id
  description               = each.key == "http" ? "Accept the private Istio gateway NodePort from the private NLB." : format("Accept the private %s NodePort from the private NLB.", upper(each.key))
  direction                 = "INGRESS"
  protocol                  = each.value.ip_protocol
  source                    = oci_core_network_security_group.private_ingress[0].id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  dynamic "tcp_options" {
    for_each = each.value.ip_protocol == "6" ? [each.value.node_port] : []
    content {
      destination_port_range {
        min = tcp_options.value
        max = tcp_options.value
      }
    }
  }

  dynamic "udp_options" {
    for_each = each.value.ip_protocol == "17" ? [each.value.node_port] : []
    content {
      destination_port_range {
        min = udp_options.value
        max = udp_options.value
      }
    }
  }
}
