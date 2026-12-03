moved {
  from = oci_network_load_balancer_backend_set.private_ingress[0]
  to   = oci_network_load_balancer_backend_set.private_ingress["http"]
}

moved {
  from = oci_network_load_balancer_backend.private_ingress[0]
  to   = oci_network_load_balancer_backend.private_ingress["http"]
}

moved {
  from = oci_network_load_balancer_listener.private_ingress[0]
  to   = oci_network_load_balancer_listener.private_ingress["http"]
}

moved {
  from = oci_core_network_security_group_security_rule.private_listener[0]
  to   = oci_core_network_security_group_security_rule.private_listener["http"]
}

moved {
  from = oci_core_network_security_group_security_rule.private_to_backend[0]
  to   = oci_core_network_security_group_security_rule.private_to_backend["http"]
}

moved {
  from = oci_core_network_security_group_security_rule.from_private_ingress[0]
  to   = oci_core_network_security_group_security_rule.from_private_ingress["http"]
}
