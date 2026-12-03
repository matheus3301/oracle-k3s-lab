mock_provider "oci" {}

override_data {
  target = data.oci_identity_availability_domains.home

  values = {
    availability_domains = [{ name = "test:SA-SAOPAULO-1-AD-1" }]
  }
}

override_data {
  target = data.oci_core_images.ubuntu[0]

  values = {
    images = [{ id = "ocid1.image.oc1.sa-saopaulo-1.example" }]
  }
}

variables {
  admin_api_signing_key  = null
  bastion_client_cidr    = "192.0.2.10/32"
  enable_private_ingress = false
  ingress_node_ports     = {}
  ssh_public_key         = "ssh-ed25519 AAAATESTEXAMPLE fixture"
  tenancy_ocid           = "ocid1.tenancy.oc1..example"
}

run "private_lab" {
  command = plan

  assert {
    condition = (
      oci_core_instance.lab.shape == "VM.Standard.A1.Flex" &&
      one(oci_core_instance.lab.shape_config).ocpus == 2 &&
      one(oci_core_instance.lab.shape_config).memory_in_gbs == 12 &&
      one(oci_core_instance.lab.source_details).boot_volume_size_in_gbs == "50"
    )
    error_message = "The lab must use a single 2 OCPU, 12 GB Ampere A1 instance with a 50 GB boot volume."
  }

  assert {
    condition = (
      !one(oci_core_instance.lab.create_vnic_details).assign_public_ip &&
      oci_core_subnet.private.prohibit_public_ip_on_vnic &&
      oci_core_subnet.private.cidr_block == "10.70.20.0/24" &&
      oci_core_subnet.public.cidr_block == "10.70.10.0/24"
    )
    error_message = "The VM must have no public IPv4, and the private and public subnets must use the agreed address ranges."
  }

  assert {
    condition = (
      length(oci_core_security_list.public.ingress_security_rules) == 0 &&
      length(oci_core_security_list.private.ingress_security_rules) == 0 &&
      !oci_core_network_security_group_security_rule.bastion_ssh.stateless &&
      one(oci_core_instance.lab.instance_options).are_legacy_imds_endpoints_disabled &&
      one(oci_core_instance.lab.launch_options).network_type == "PARAVIRTUALIZED" &&
      one(oci_core_instance.lab.launch_options).boot_volume_type == "PARAVIRTUALIZED" &&
      one(oci_core_instance.lab.launch_options).is_pv_encryption_in_transit_enabled
    )
    error_message = "The lab requires NSG-only ingress, stateful Bastion SSH, IMDSv2, and encrypted boot volume traffic."
  }

  assert {
    condition = (
      length(oci_network_load_balancer_network_load_balancer.ingress) == 0 &&
      length(oci_network_load_balancer_network_load_balancer.private_ingress) == 0 &&
      output.private_ingress_route == null
    )
    error_message = "Public and private ingress must be disabled by default."
  }
}

run "istio_ingress" {
  command = plan

  variables {
    ingress_node_ports = {
      http  = 30080
      https = 30443
    }
  }

  assert {
    condition = (
      length(oci_network_load_balancer_network_load_balancer.ingress) == 1 &&
      !oci_network_load_balancer_network_load_balancer.ingress[0].is_private &&
      oci_network_load_balancer_listener.ingress["http"].port == 80 &&
      oci_network_load_balancer_listener.ingress["https"].port == 443 &&
      oci_network_load_balancer_backend.instance["http"].port == 30080 &&
      oci_network_load_balancer_backend.instance["https"].port == 30443 &&
      !oci_network_load_balancer_backend_set.ingress["https"].is_preserve_source &&
      oci_core_network_security_group_security_rule.from_ingress["https"].source_type == "NETWORK_SECURITY_GROUP"
    )
    error_message = "Opt-in ingress must use one public NLB and map only the configured HTTP and HTTPS listeners to their NodePorts."
  }
}

run "private_istio_ingress" {
  command = plan

  variables {
    enable_private_ingress = true
    ingress_node_ports     = { http = 30080, https = 30443 }
  }

  assert {
    condition = (
      length(oci_network_load_balancer_network_load_balancer.ingress) == 1 &&
      length(oci_network_load_balancer_network_load_balancer.private_ingress) == 1 &&
      oci_network_load_balancer_network_load_balancer.private_ingress[0].is_private &&
      !oci_network_load_balancer_network_load_balancer.private_ingress[0].is_preserve_source_destination &&
      !oci_network_load_balancer_backend_set.private_ingress["http"].is_preserve_source &&
      output.private_ingress_route == "10.70.20.10/32" &&
      oci_network_load_balancer_listener.private_ingress["http"].port == 80 &&
      oci_network_load_balancer_backend.private_ingress["http"].port == 31080 &&
      oci_network_load_balancer_listener.private_ingress["https"].port == 443 &&
      oci_network_load_balancer_backend.private_ingress["https"].port == 31443 &&
      oci_network_load_balancer_listener.private_ingress["dns"].port == 53 &&
      oci_network_load_balancer_listener.private_ingress["dns"].protocol == "TCP_AND_UDP" &&
      oci_network_load_balancer_backend.private_ingress["dns"].port == 31053 &&
      oci_core_network_security_group_security_rule.private_listener["https"].source_type == "NETWORK_SECURITY_GROUP" &&
      oci_core_network_security_group_security_rule.private_listener["dns-udp"].protocol == "17" &&
      oci_core_network_security_group_security_rule.from_private_ingress["dns-udp"].source_type == "NETWORK_SECURITY_GROUP" &&
      oci_core_network_security_group_security_rule.from_private_ingress["dns-udp"].protocol == "17"
    )
    error_message = "Private ingress must keep a separate private VIP and NAT backend with security-group scoped traffic."
  }
}

run "reject_shared_node_port" {
  command = plan

  variables {
    enable_private_ingress = true
    ingress_node_ports     = { http = 31080 }
  }

  expect_failures = [oci_network_load_balancer_network_load_balancer.private_ingress]
}

run "reject_ssh_listener" {
  command = plan

  variables {
    ingress_node_ports = { ssh = 30022 }
  }

  expect_failures = [var.ingress_node_ports]
}
