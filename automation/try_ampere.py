"""Retry the single Always Free lab VM using the local OCI signing key and Terraform state."""

import argparse
import configparser
import fcntl
import json
import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
LOCAL = Path.home() / ".oci" / "k3s-lab-automation"
OCI_CONFIG = LOCAL.parent / "config"
PROFILE = "K3S_LAB_AUTOMATION"
REGION = "sa-saopaulo-1"
ADDRESS = "oci_core_instance.lab"
NAME = "k3s-lab-01"
SHAPE = "VM.Standard.A1.Flex"
OCPUS, MEMORY, BOOT_GB = 2, 12, 50
NOTIFIED = LOCAL / "running-notified"
OCI = [
    "/opt/homebrew/bin/uvx", "--python", "3.12", "--from", "oci-cli==3.97.1", "oci",
    "--config-file", str(OCI_CONFIG), "--profile", PROFILE, "--auth", "api_key", "--region", REGION,
    "--output", "json",
]


def command(args, description, *, capacity_race=False):
    env = {
        key: value for key, value in os.environ.items()
        if not key.startswith(("OCI_", "TF_CLI_ARGS", "TF_VAR_"))
        and key not in {"TF_DATA_DIR", "TF_WORKSPACE", "TF_LOG", "TF_LOG_PATH"}
    }
    env.update(TF_IN_AUTOMATION="1", SUPPRESS_LABEL_WARNING="True")
    result = subprocess.run(args, cwd=ROOT, env=env, capture_output=True, text=True)
    if result.returncode:
        details = result.stdout + result.stderr
        if capacity_race and "out of host capacity" in details.lower():
            return None
        log = LOCAL / "last-error.log"
        log.write_text(details)
        raise RuntimeError(f"{description} failed. See {log}.")
    return result.stdout


def oci(*args):
    raw = command([*OCI, *args], args[2])
    if not raw.strip() and args[2] == "list":
        return []
    return json.loads(raw)["data"]


def managed_resources(state):
    return {
        item["address"]: item["values"]
        for item in state["values"]["root_module"]["resources"]
        if item["mode"] == "managed"
    }


def inventory_fits(tenancy, domain):
    children = oci("iam", "compartment", "list", "--compartment-id", tenancy,
                   "--compartment-id-in-subtree", "true", "--access-level", "ANY", "--all")
    compartments = [tenancy, *[item["id"] for item in children if item["lifecycle-state"] != "DELETED"]]
    used_gb = 0
    for compartment in compartments:
        scope = ("--compartment-id", compartment, "--all")
        instances = oci("compute", "instance", "list", *scope)
        if any(item["lifecycle-state"] != "TERMINATED"
               and (item["shape"] == SHAPE or item["display-name"] == NAME) for item in instances):
            return False
        boot_volumes = oci("bv", "boot-volume", "list", *scope, "--availability-domain", domain)
        block_volumes = oci("bv", "volume", "list", *scope)
        used_gb += sum(int(item["size-in-gbs"]) for item in boot_volumes + block_volumes
                       if item["lifecycle-state"] != "TERMINATED")
    return used_gb + BOOT_GB <= 200


def validate_plan(plan, tenancy, domain, subnet_id):
    changes = [item for item in plan["resource_changes"]
               if item["mode"] == "managed" and item["change"]["actions"] != ["no-op"]]
    if len(changes) != 1 or changes[0]["address"] != ADDRESS or changes[0]["change"]["actions"] != ["create"]:
        raise RuntimeError("Terraform must plan exactly one change: creation of the lab VM.")

    instance = changes[0]["change"]["after"]
    vnic, = instance["create_vnic_details"]
    sizing, = instance["shape_config"]
    source, = instance["source_details"]
    variables = plan["variables"]
    if (
        variables["oci_auth"]["value"] != "APIKey"
        or variables["oci_profile"]["value"] != PROFILE
        or variables["ubuntu_image_ocid"]["value"] is not None
        or instance["compartment_id"] != tenancy
        or instance["availability_domain"] != domain
        or instance["display_name"] != NAME
        or instance["shape"] != SHAPE
        or sizing["ocpus"] != OCPUS
        or sizing["memory_in_gbs"] != MEMORY
        or source["source_type"] != "image"
        or str(source["boot_volume_size_in_gbs"]) != str(BOOT_GB)
        or str(source["boot_volume_vpus_per_gb"]) != "10"
        or vnic["subnet_id"] != subnet_id
        or vnic["assign_public_ip"] not in (False, "false")
    ):
        raise RuntimeError("Terraform changed the approved lab VM configuration.")


def instance_result(state, subnet_id):
    instance = oci("compute", "instance", "get", "--instance-id", state["id"])
    if (
        instance["display-name"] != NAME
        or instance["shape"] != SHAPE
        or instance["shape-config"]["ocpus"] != OCPUS
        or instance["shape-config"]["memory-in-gbs"] != MEMORY
    ):
        raise RuntimeError("The VM in Terraform state differs from the approved lab VM.")
    if instance["lifecycle-state"] in {"PROVISIONING", "STARTING"}:
        return "pending"
    if instance["lifecycle-state"] != "RUNNING":
        raise RuntimeError(f"The lab VM is {instance['lifecycle-state']}.")
    vnics = oci("compute", "instance", "list-vnics", "--instance-id", state["id"], "--all")
    if len(vnics) != 1 or vnics[0]["subnet-id"] != subnet_id or vnics[0].get("public-ip"):
        raise RuntimeError("The lab VM is missing its expected private VNIC.")
    return "running"


def run(args):
    if NOTIFIED.exists():
        return "complete"

    config = configparser.ConfigParser(interpolation=None)
    config.read(OCI_CONFIG)
    profile = config[PROFILE]
    if profile["region"] != REGION or Path(profile["key_file"]).resolve() != LOCAL / "api_key.pem":
        raise RuntimeError("The local OCI automation profile has changed.")
    tenancy = profile["tenancy"]

    install = command(["/opt/homebrew/bin/mise", "where", "terraform@1.17.2"], "Find Terraform").strip()
    terraform = [str(Path(install) / "terraform"), "-chdir=terraform"]
    resources = managed_resources(json.loads(command([*terraform, "show", "-json"], "Read Terraform state")))
    subnet = resources["oci_core_subnet.private"]
    if subnet["compartment_id"] != tenancy or subnet["cidr_block"] != "10.70.20.0/24":
        raise RuntimeError("The private subnet in Terraform state has changed.")
    subnet_id = subnet["id"]
    if ADDRESS in resources:
        result = instance_result(resources[ADDRESS], subnet_id)
        if args.mark_notified and result == "running":
            NOTIFIED.touch(mode=0o600)
            return "complete"
        return result
    if args.mark_notified:
        raise RuntimeError("There is no Terraform-managed lab VM to mark as notified.")

    domain, = oci("iam", "availability-domain", "list", "--compartment-id", tenancy)
    domain_name = domain["name"]
    request = [{"instanceShape": SHAPE, "instanceShapeConfig": {"ocpus": OCPUS, "memoryInGBs": MEMORY}}]
    capacity = oci("compute", "compute-capacity-report", "create", "--compartment-id", tenancy,
                   "--availability-domain", domain_name, "--shape-availabilities", json.dumps(request))
    availability, = capacity["shape-availabilities"]
    status = availability["availability-status"]
    if status not in {"AVAILABLE", "OUT_OF_HOST_CAPACITY"}:
        raise RuntimeError(f"The Oracle capacity report returned {status}.")
    available = status == "AVAILABLE" and availability.get("available-count") != 0
    if not available and not args.check:
        return "capacity_unavailable"
    if not inventory_fits(tenancy, domain_name):
        raise RuntimeError("Another lab or A1 VM exists, or there is less than 50 GB of free volume allowance.")

    with tempfile.TemporaryDirectory(prefix="plan-", dir=LOCAL) as temporary:
        plan_path = str(Path(temporary) / "lab.tfplan")
        command([*terraform, "plan", "-input=false", "-no-color", f"-out={plan_path}",
                 "-var=oci_auth=APIKey", f"-var=oci_profile={PROFILE}"], "Plan the lab VM")
        plan = json.loads(command([*terraform, "show", "-json", plan_path], "Read the saved plan"))
        validate_plan(plan, tenancy, domain_name, subnet_id)
        if args.check:
            return "verified_available" if available else "verified_capacity_unavailable"
        outcome = command([*terraform, "apply", "-input=false", "-no-color", plan_path],
                          "Apply the saved plan", capacity_race=True)
        if outcome is None:
            return "capacity_unavailable"

    applied = managed_resources(json.loads(command([*terraform, "show", "-json"], "Read applied state")))
    return instance_result(applied[ADDRESS], subnet_id)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="Verify credentials, inventory, capacity, and plan without applying.")
    modes.add_argument("--mark-notified", action="store_true", help="Record a successful Bark push for the running VM.")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        with (LOCAL / "retry.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            print(json.dumps({"result": run(args)}))
    except BlockingIOError:
        print(json.dumps({"result": "already_running"}))
    except (RuntimeError, KeyError, ValueError, OSError) as error:
        parser.exit(status=1, message=f"{error}\n")


if __name__ == "__main__":
    main()
