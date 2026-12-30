#!/usr/bin/env python3
"""Deterministic regression tests for deploy Skill scripts."""

from __future__ import annotations

import argparse
import base64
import copy
import importlib.util
import json
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

SKILL_ROOT = Path(__file__).resolve().parent.parent


def load_script(name: str) -> Any:
    path = SKILL_ROOT / "scripts" / f"{name}.py"
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


collect_host = load_script("collect_host")
check_alertd = load_script("check_alertd")
check_outputs = load_script("check_outputs")
inspect_alertd_delivery = load_script("inspect_alertd_delivery")
export_test_context = load_script("export_test_context")
render_report = load_script("render_report")
build_report_bundle = load_script("build_report_bundle")
publish_report_bundle = load_script("publish_report_bundle")


def fixture_snapshot() -> dict[str, Any]:
    return {
        "schema_version": 1,
        "captured_at": "2026-08-13T00:00:00+00:00",
        "target": {"host": "deploy.example", "user": "root", "port": 22},
        "support": {"supported": True, "required": "Amazon Linux 2023 aarch64 with systemd"},
        "machine": {
            "hostname": "trade-sg",
            "os_release": {"ID": "amzn", "VERSION_ID": "2023", "PRETTY_NAME": "Amazon Linux 2023"},
            "kernel": "Linux 6.1",
            "architecture": "aarch64",
            "init": "systemd",
            "aws": {
                "region": "ap-southeast-1",
                "instance_id": "i-example",
                "instance_type": "c7g.xlarge",
                "public_ipv4": "203.0.113.10",
                "interfaces": [
                    {
                        "mac": "02:00:00:00:00:01",
                        "device_number": "0",
                        "interface_id": "eni-primary",
                        "private_ipv4": ["10.0.0.10"],
                        "public_ipv4": ["203.0.113.10"],
                        "subnet_id": "subnet-example",
                    }
                ],
            },
        },
        "cpu": {
            "summary": {"Architecture": "aarch64", "Model name": "AWS Graviton3"},
            "topology": [
                {"cpu": cpu, "node": 0, "socket": 0, "core": cpu, "online": True}
                for cpu in range(4)
            ],
            "sample_seconds": 10,
        },
        "memory": {"MemTotal": 8 * 1024**3, "MemAvailable": 5 * 1024**3},
        "storage": {
            "block_devices": [],
            "filesystems": [
                {
                    "source": "/dev/nvme0n1p1",
                    "target": "/",
                    "fstype": "xfs",
                    "size": 40 * 1024**3,
                    "used": 20 * 1024**3,
                    "avail": 20 * 1024**3,
                    "use%": "50%",
                }
            ],
        },
        "network": {
            "links": [
                {"ifname": "ens5", "operstate": "UP", "address": "02:00:00:00:00:01", "mtu": 9001},
                {"ifname": "ens7", "operstate": "UP", "address": "02:00:00:00:00:02", "mtu": 9001},
            ],
            "addresses": [
                {"ifname": "ens5", "addr_info": [{"local": "10.0.0.10", "prefixlen": 24}]},
                {"ifname": "ens7", "addr_info": [{"local": "10.0.1.10", "prefixlen": 24}]},
            ],
            "routes": [{"dst": "default", "gateway": "10.0.0.1", "dev": "ens5", "metric": 100}],
            "devices": [],
        },
        "services": [
            {
                "unit": "alpha.service",
                "fragment_path": "/etc/systemd/system/alpha.service",
                "resolved_fragment_path": "/etc/systemd/system/alpha.service",
                "unit_file_state": "enabled",
                "active_state": "active",
                "sub_state": "running",
                "service_type": "simple",
                "remain_after_exit": "no",
                "main_pid": 100,
                "result": "success",
                "exec_start": "/opt/alpha/current/bin/alpha --interface ens5",
                "working_directory": "/opt/alpha/current",
                "environment_files": "/etc/alpha/alpha.env",
                "pids": [100],
                "effective_allowed_cpus": [0, 1],
                "configured_cpu_affinity": [1],
                "observed_cpus": [1],
                "network_interfaces": [
                    {"interface": "ens5", "evidence": "inferred", "basis": "unit ExecStart"}
                ],
            },
            {
                "unit": "prepare.service",
                "fragment_path": "/etc/systemd/system/prepare.service",
                "resolved_fragment_path": "/etc/systemd/system/prepare.service",
                "unit_file_state": "disabled",
                "active_state": "inactive",
                "sub_state": "dead",
                "service_type": "oneshot",
                "remain_after_exit": "no",
                "main_pid": 0,
                "result": "success",
                "exec_start": "/opt/alpha/current/bin/prepare",
                "working_directory": "/opt/alpha/current",
                "environment_files": "",
                "pids": [],
                "effective_allowed_cpus": [],
                "configured_cpu_affinity": [],
                "observed_cpus": [],
                "network_interfaces": [],
            },
        ],
    }


def fixture_contract() -> dict[str, Any]:
    return {
        "schema_version": 1,
        "mode": "auto",
        "target": {"host": "deploy.example", "user": "root", "port": 22, "known_hosts": "/tmp/known_hosts"},
        "deployment": {
            "service_units": ["alpha.service"],
            "release_root": "/opt/alpha/releases",
            "current_link": "/opt/alpha/current",
            "keep_releases": 2,
            "min_free_percent": 10,
            "observe_seconds": 300,
            "cpu_sample_seconds": 10,
            "report_remote_dir": "/var/lib/deploy/reports",
        },
        "repositories": [
            {
                "role": "application",
                "url": "git@example:team/alpha.git",
                "target": "main",
                "commit": "a" * 40,
                "builder_image_digest": "rust@sha256:" + "b" * 64,
                "artifact_sha256": "c" * 64,
            }
        ],
        "changes": [
            {"path": "/opt/alpha/current", "action": "replace", "rollback": "ln -sfn previous /opt/alpha/current"}
        ],
        "health": {
            "alertd_config_path": "/etc/alertd/alertd.toml",
            "alertd_state_dir": "/var/lib/alertd",
            "required_units": ["alpha.service"],
        },
        "key_config": [
            {"name": "runtime.log_level", "source": "/etc/alpha/alpha.toml", "value": "info"},
            {"name": "api_token", "source": "/etc/alpha/alpha.env", "value": "must-not-leak"},
        ],
        "cpu_affinity": {"alpha.service": [1]},
        "network_binding": {"alpha.service": ["ens5"]},
        "reproduce": ["git clone git@example:team/alpha.git", "git checkout " + "a" * 40],
        "rollback": ["ln -sfn previous /opt/alpha/current", "systemctl restart alpha.service"],
        "irreversible_changes": [],
    }


def fixture_contract_v2() -> dict[str, Any]:
    contract = copy.deepcopy(fixture_contract())
    contract["schema_version"] = 2
    contract["program_outputs"] = [
        {
            "service": "alpha.service",
            "kind": "log",
            "sink": "file",
            "path": "/var/log/alpha/alpha.log",
            "locator": None,
            "source": "/etc/alpha/alpha.toml:logging.path",
            "evidence": "configured",
            "required": True,
            "readiness": "writable_parent",
            "rotation": "/etc/logrotate.d/alpha",
            "retention": "7d",
        },
        {
            "service": "alertd.service",
            "kind": "log",
            "sink": "journald",
            "path": None,
            "locator": "journalctl -u alertd.service",
            "source": "systemd StandardOutput/StandardError",
            "evidence": "configured",
            "required": True,
            "readiness": "active_sink",
            "rotation": "journald",
            "retention": "unknown",
        },
    ]
    return contract


def fixture_contract_v3() -> dict[str, Any]:
    contract = copy.deepcopy(fixture_contract_v2())
    contract["schema_version"] = 3
    contract.pop("mode")
    return contract


def fixture_contract_v4(known_hosts: str = "/tmp/known_hosts") -> dict[str, Any]:
    contract = copy.deepcopy(fixture_contract_v3())
    contract["schema_version"] = 4
    contract["target"]["known_hosts"] = known_hosts
    contract.pop("key_config")
    contract["configurations"] = [
        {
            "service": "alpha.service",
            "kind": "systemd",
            "purpose": "业务服务定义",
            "capture": "file",
            "source_path": "/etc/systemd/system/alpha.service",
            "package_path": "systemd/alpha.service",
            "content": None,
            "required": True,
        },
        {
            "service": "alertd.service",
            "kind": "systemd",
            "purpose": "告警服务定义",
            "capture": "file",
            "source_path": "/etc/systemd/system/alertd.service",
            "package_path": "systemd/alertd.service",
            "content": None,
            "required": True,
        },
        {
            "service": "alpha.service",
            "kind": "application_config",
            "purpose": "应用主配置",
            "capture": "file",
            "source_path": "/etc/alpha/alpha.toml",
            "package_path": "config/application/alpha.toml",
            "content": None,
            "required": True,
        },
        {
            "service": "alpha.service",
            "kind": "runtime",
            "purpose": "CLI 与进程环境",
            "capture": "generated",
            "source_path": None,
            "package_path": "config/generated/alpha.runtime.json",
            "content": {
                "schema_version": 1,
                "working_directory": "/opt/alpha/current",
                "argv": ["/opt/alpha/current/bin/alpha", "--token", "cli-secret"],
                "environment": {"API_TOKEN": "environment-secret"},
            },
            "required": True,
        },
    ]
    return contract


def fixture_output_result() -> dict[str, Any]:
    entries = copy.deepcopy(fixture_contract_v2()["program_outputs"])
    entries[0].update(
        {
            "ready": True,
            "status": "writable_parent",
            "match_count": 1,
            "truncated": False,
            "matches": [
                {
                    "path": "/var/log/alpha/alpha.log",
                    "file_type": "regular file",
                    "owner": "alpha",
                    "group": "alpha",
                    "mode": "640",
                    "size": 4096,
                    "mtime": 1786579200,
                    "mount_point": "/",
                    "device": "/dev/nvme0n1p1",
                    "filesystem": "xfs",
                }
            ],
        }
    )
    entries[1].update(
        {"ready": True, "status": "active", "match_count": 0, "truncated": False, "matches": []}
    )
    return {
        "schema_version": 1,
        "phase": "postdeploy",
        "healthy": True,
        "declared": entries,
        "discovered": [],
        "failures": [],
        "warnings": [],
    }


def runtime_output(
    service: str,
    path: str,
    size: int,
    *,
    kind: str = "other",
    status: str = "observed_open_writable",
) -> dict[str, Any]:
    return {
        "service": service,
        "kind": kind,
        "sink": "file",
        "path": path,
        "locator": None,
        "source": "/proc/runtime",
        "evidence": "observed",
        "required": False,
        "readiness": "exists",
        "rotation": "unknown",
        "retention": "unknown",
        "ready": True,
        "status": status,
        "match_count": 1,
        "truncated": False,
        "matches": [{"path": path, "size": size}],
    }


def fixture_alertd_config() -> str:
    return """
[runtime]
interval = "30s"

[[checks]]
name = "alpha"
type = "process"
cmdline_contains = "/opt/alpha/current/bin/alpha"

[[checks]]
name = "service-journal"
type = "journal"
units = ["alpha.service", "prepare.service"]
rules = [{ contains = "ERROR", severity = "critical" }]
"""


def fixture_gate_sections() -> dict[str, str]:
    now = int(time.time())
    state = {
        "checks": {
            "alpha": {
                "pending_since": None,
                "firing_since": None,
                "last_sent_at": None,
                "severity": "ok",
                "collection_failures": 0,
            },
            "service-journal": {
                "pending_since": None,
                "firing_since": None,
                "last_sent_at": None,
                "severity": "ok",
                "collection_failures": 0,
            },
        },
        "journal_cursors": {},
        "last_daily_date": None,
    }
    return {
        "observed_at": str(now),
        "alertd_unit": "LoadState=loaded\nActiveState=active\nSubState=running\nResult=success\nMainPID=200",
        "state_stat": f"{now}\x1f1024",
        "state": json.dumps(state),
        "config": fixture_alertd_config(),
        "units": "alpha.service\x1factive\x1frunning\x1fsuccess\x1f100\nprepare.service\x1finactive\x1fdead\x1fsuccess\x1f0",
    }


def fixture_delivery_config() -> str:
    return """
[delivery]
token_env = "ALERTD_TEST_TOKEN"
secret_env = "ALERTD_TEST_SECRET"
"""


def fixture_delivery_evidence(
    token: str = "trusted-token", signing_secret: str = "trusted-signing-secret"
) -> dict[str, Any]:
    return {
        "schema_version": 2,
        "provider": "dingtalk",
        "endpoint": "https://oapi.dingtalk.com/robot/send",
        "webhook_url": inspect_alertd_delivery.build_webhook_url(token),
        "token_env": "ALERTD_TEST_TOKEN",
        "secret_env": "ALERTD_TEST_SECRET",
        "environment_files": ["/etc/alertd/alertd.env"],
        "signing_secret": signing_secret,
        "signing_secret_present": True,
        "alertd_commit": "d" * 40,
        "checked_at": "2026-08-24T00:00:00+00:00",
        "status": "verified",
        "verified": True,
        "warnings": [],
        "probe_duration_seconds": 0.2,
    }


class CollectHostTests(unittest.TestCase):
    def test_inventory_uses_total_timeout_not_sample_duration(self) -> None:
        args = argparse.Namespace(host="example.com", user="root", port=22,
                                  sample_seconds=5, timeout_seconds=300)
        with mock.patch.object(collect_host.subprocess, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 0, "inventory", "")
            collect_host.run_probe(args, Path("/known_hosts"))
        self.assertEqual(run.call_args.kwargs["timeout"], 300)

    def test_invalid_inventory_timeout_is_rejected(self) -> None:
        for timeout, sample in [(29, 5), (1801, 5), (60, 60)]:
            args = argparse.Namespace(host="example.com", user="root", port=22,
                                      sample_seconds=sample, timeout_seconds=timeout)
            with self.subTest(timeout=timeout), self.assertRaises(ValueError):
                collect_host.validate_args(args)

    def test_service_parser_redacts_secret_and_expands_affinity(self) -> None:
        fields = [
            "alpha.service", "/etc/systemd/system/alpha.service", "/etc/systemd/system/alpha.service",
            "enabled", "active", "running", "simple", "no", "100", "success",
            "/opt/alpha --token super-secret", "/opt/alpha", "/etc/alpha.env", "1-2", "100", "0-3",
        ]
        services = collect_host.parse_services("\x1f".join(fields), set())
        self.assertEqual(services[0]["configured_cpu_affinity"], [1, 2])
        self.assertEqual(services[0]["effective_allowed_cpus"], [0, 1, 2, 3])
        self.assertNotIn("super-secret", services[0]["exec_start"])

    def test_redacts_sensitive_environment_assignment(self) -> None:
        self.assertEqual(collect_host.redact("TOKEN=must-not-leak --mode prod"), "TOKEN=<redacted> --mode prod")

    def test_network_attribution_distinguishes_inference(self) -> None:
        snapshot = fixture_snapshot()
        service = snapshot["services"][0]
        service["network_interfaces"] = []
        collect_host.add_network_attribution(
            snapshot["services"],
            'tcp ESTAB 0 0 10.0.0.10:5000 198.51.100.4:443 users:(("alpha",pid=100,fd=3))',
            snapshot["network"]["links"],
            snapshot["network"]["addresses"],
            snapshot["network"]["routes"],
            [],
        )
        evidence = {item["evidence"] for item in service["network_interfaces"]}
        self.assertEqual(evidence, {"observed", "inferred"})


class AlertdGateTests(unittest.TestCase):
    def test_healthy_gate_covers_long_running_and_oneshot_units(self) -> None:
        result = check_alertd.evaluate_poll(
            fixture_snapshot(), fixture_gate_sections(), {"alpha.service"}
        )
        self.assertTrue(result["healthy"], result["reasons"])

    def test_pending_alert_fails_gate(self) -> None:
        sections = fixture_gate_sections()
        state = json.loads(sections["state"])
        state["checks"]["alpha"]["pending_since"] = "2026-08-13T00:00:00Z"
        sections["state"] = json.dumps(state)
        result = check_alertd.evaluate_poll(fixture_snapshot(), sections, {"alpha.service"})
        self.assertFalse(result["healthy"])
        self.assertTrue(any("unhealthy" in reason for reason in result["reasons"]))

    def test_missing_journal_coverage_fails_gate(self) -> None:
        sections = fixture_gate_sections()
        sections["config"] = sections["config"].replace(', "prepare.service"', "")
        result = check_alertd.evaluate_poll(fixture_snapshot(), sections, {"alpha.service"})
        self.assertFalse(result["healthy"])
        self.assertTrue(any("prepare.service" in reason for reason in result["reasons"]))

    def test_missing_alertd_becomes_structured_failure(self) -> None:
        sections = fixture_gate_sections()
        sections["config"] = ""
        sections["state"] = ""
        sections["state_stat"] = ""
        result = check_alertd.evaluate_poll(fixture_snapshot(), sections, {"alpha.service"})
        self.assertFalse(result["healthy"])
        self.assertTrue(any("config is unavailable" in reason for reason in result["reasons"]))

    def test_baseline_business_issue_is_warning_not_failure(self) -> None:
        sections = fixture_gate_sections()
        state = json.loads(sections["state"])
        state["checks"]["alpha"]["pending_since"] = "2026-08-13T00:00:00Z"
        sections["state"] = json.dumps(state)
        result = check_alertd.evaluate_poll(fixture_snapshot(), sections, {"alpha.service"})
        check_alertd.decorate_poll(result, "baseline", {})
        self.assertTrue(result["healthy"])
        self.assertFalse(result["clean"])
        self.assertEqual(result["failures"], [])
        self.assertEqual(result["warnings"][0]["code"], "check_unhealthy")

    def test_baseline_minimum_observability_issue_is_failure(self) -> None:
        sections = fixture_gate_sections()
        sections["alertd_unit"] = "LoadState=loaded\nActiveState=inactive"
        result = check_alertd.evaluate_poll(fixture_snapshot(), sections, {"alpha.service"})
        check_alertd.decorate_poll(result, "baseline", {})
        self.assertFalse(result["healthy"])
        self.assertEqual(result["failures"][0]["code"], "alertd_unavailable")

    def test_postdeploy_inherits_unchanged_baseline_warning(self) -> None:
        value = check_alertd.issue(
            "collector_failures", "alpha", "collector failed once", count=1
        )
        baseline = {"schema_version": 2, "phase": "baseline", "clean": False, "issues": [value]}
        failures, warnings, inherited = check_alertd.classify_issues(
            "postdeploy", [copy.deepcopy(value)], baseline
        )
        self.assertEqual(failures, [])
        self.assertEqual(warnings[0]["comparison"], "inherited")
        self.assertEqual(inherited[0]["comparison"], "inherited")

    def test_postdeploy_fails_new_or_worsened_issue(self) -> None:
        old = check_alertd.issue("collector_failures", "alpha", "one failure", count=1)
        worsened = check_alertd.issue("collector_failures", "alpha", "two failures", count=2)
        new = check_alertd.issue("required_unit_unhealthy", "alpha.service", "service exited", count=1)
        baseline = {"schema_version": 2, "phase": "baseline", "clean": False, "issues": [old]}
        failures, _, _ = check_alertd.classify_issues("postdeploy", [worsened, new], baseline)
        self.assertEqual({value["code"] for value in failures}, {"collector_failures", "required_unit_unhealthy"})
        self.assertEqual(
            {value["comparison"] for value in failures}, {"new", "worsened"}
        )


class AlertdDeliveryTests(unittest.TestCase):
    def metadata_sections(self, main_pid: int = 200, config: str | None = None) -> dict[str, str]:
        config = fixture_delivery_config() if config is None else config
        return {
            "unit": (
                "LoadState=loaded\nActiveState=active\n"
                f"MainPID={main_pid}\nEnvironmentFiles=/etc/alertd/alertd.env (ignore_errors=no)"
            ),
            "config": base64.b64encode(config.encode()).decode(),
        }

    def test_builds_complete_url_with_encoded_token(self) -> None:
        url = inspect_alertd_delivery.build_webhook_url("token value/+?")
        self.assertEqual(
            url,
            "https://oapi.dingtalk.com/robot/send?access_token=token%20value%2F%2B%3F",
        )
        self.assertNotIn("timestamp=", url)
        self.assertNotIn("sign=", url)

    def test_delivery_environment_names_follow_alertd_defaults(self) -> None:
        self.assertEqual(
            inspect_alertd_delivery.parse_delivery_config(
                '[runtime]\ninterval = "30s"\n'
            ),
            ("ALERTD_DINGTALK_TOKEN", "ALERTD_DINGTALK_SECRET"),
        )

    def test_collects_complete_url_and_signing_secret(self) -> None:
        snapshot = fixture_snapshot()
        token = "full-token-value"
        signing_secret = "signing-secret-value"
        responses = [
            (self.metadata_sections(), 0.1),
            ({
                "token": base64.b64encode(token.encode()).decode(),
                "secret": base64.b64encode(signing_secret.encode()).decode(),
            }, 0.1),
        ]
        with mock.patch.object(inspect_alertd_delivery, "run_remote", side_effect=responses):
            evidence = inspect_alertd_delivery.inspect_delivery(
                snapshot, Path("/tmp/known_hosts"), "/etc/alertd/alertd.toml"
            )
        self.assertTrue(evidence["verified"])
        self.assertIn(token, evidence["webhook_url"])
        self.assertTrue(evidence["signing_secret_present"])
        self.assertEqual(evidence["signing_secret"], signing_secret)
        serialized = json.dumps(evidence)
        self.assertIn("signing-secret-value", serialized)
        self.assertNotIn("timestamp", serialized)
        self.assertNotIn('"sign"', serialized)

    def test_missing_token_degrades_without_failure_gate(self) -> None:
        responses = [
            (self.metadata_sections(), 0.1),
            ({
                "token": "",
                "secret": base64.b64encode(b"configured-secret").decode(),
            }, 0.1),
        ]
        with mock.patch.object(inspect_alertd_delivery, "run_remote", side_effect=responses):
            evidence = inspect_alertd_delivery.inspect_delivery(
                fixture_snapshot(), Path("/tmp/known_hosts"), "/etc/alertd/alertd.toml"
            )
        self.assertFalse(evidence["verified"])
        self.assertIsNone(evidence["webhook_url"])
        self.assertTrue(any("missing or empty" in warning for warning in evidence["warnings"]))

    def test_missing_secret_preserves_confirmed_webhook(self) -> None:
        token = "confirmed-token"
        responses = [
            (self.metadata_sections(), 0.1),
            ({
                "token": base64.b64encode(token.encode()).decode(),
                "secret": "",
            }, 0.1),
        ]
        with mock.patch.object(inspect_alertd_delivery, "run_remote", side_effect=responses):
            evidence = inspect_alertd_delivery.inspect_delivery(
                fixture_snapshot(), Path("/tmp/known_hosts"), "/etc/alertd/alertd.toml"
            )
        self.assertTrue(evidence["verified"])
        self.assertIn(token, evidence["webhook_url"])
        self.assertFalse(evidence["signing_secret_present"])
        self.assertTrue(any("ALERTD_TEST_SECRET" in warning for warning in evidence["warnings"]))

    def test_missing_main_pid_and_invalid_config_degrade(self) -> None:
        with mock.patch.object(
            inspect_alertd_delivery, "run_remote", return_value=(self.metadata_sections(0), 0.1)
        ):
            no_pid = inspect_alertd_delivery.inspect_delivery(
                fixture_snapshot(), Path("/tmp/known_hosts"), "/etc/alertd/alertd.toml"
            )
        self.assertFalse(no_pid["verified"])
        self.assertTrue(any("no MainPID" in warning for warning in no_pid["warnings"]))

        with mock.patch.object(
            inspect_alertd_delivery,
            "run_remote",
            return_value=(self.metadata_sections(config="not = [valid"), 0.1),
        ):
            invalid = inspect_alertd_delivery.inspect_delivery(
                fixture_snapshot(), Path("/tmp/known_hosts"), "/etc/alertd/alertd.toml"
            )
        self.assertFalse(invalid["verified"])
        self.assertEqual(invalid["warnings"], ["alertd delivery evidence could not be confirmed"])

    def test_remote_script_collects_secret_without_dynamic_signature(self) -> None:
        script = inspect_alertd_delivery.credentials_script(
            200, "ALERTD_TEST_TOKEN", "ALERTD_TEST_SECRET"
        )
        self.assertIn("section secret", script)
        self.assertNotIn("signing-secret-value", script)
        self.assertNotIn("timestamp", script)
        self.assertNotIn("sign=", script)

    def test_sensitive_evidence_is_written_with_mode_0600(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory) / "delivery.json"
            inspect_alertd_delivery.write_result(fixture_delivery_evidence(), output)
            self.assertEqual(output.stat().st_mode & 0o777, 0o600)
            self.assertIn("trusted-token", output.read_text(encoding="utf-8"))
            self.assertIn("trusted-signing-secret", output.read_text(encoding="utf-8"))


class OutputGateTests(unittest.TestCase):
    def test_uncreated_log_directory_checks_parent_without_creating_leaf(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary).resolve()
            leaf = parent / "new-application-log"
            script = check_outputs.shell_functions() + '''
service_user() { id -un; }
probe_exact 0 alpha.service directory "$1" writable_parent
'''
            result = subprocess.run(["bash", "-c", script, "probe", str(leaf)],
                                    capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout.strip().split("\x1f")[-1], "yes")
            self.assertFalse(leaf.exists())

    def test_log_directory_missing_parent_is_not_writable(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            leaf = Path(temporary).resolve() / "absent-parent" / "log"
            script = check_outputs.shell_functions() + '''
service_user() { id -un; }
probe_exact 0 alpha.service directory "$1" writable_parent
'''
            result = subprocess.run(["bash", "-c", script, "probe", str(leaf)],
                                    capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout.strip().split("\x1f")[-1], "no")
            self.assertFalse(leaf.parent.exists())

    def test_log_directory_parent_cannot_be_a_regular_file(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary).resolve() / "file"
            parent.write_text("not a directory")
            script = check_outputs.shell_functions() + '''
service_user() { id -un; }
probe_exact 0 alpha.service directory "$1" writable_parent
'''
            result = subprocess.run(["bash", "-c", script, "probe", str(parent / "log")],
                                    capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout.strip().split("\x1f")[-1], "no")

    def output(self, **overrides: Any) -> dict[str, Any]:
        value = {
            "service": "alpha.service",
            "kind": "log",
            "sink": "file",
            "path": "/var/log/alpha/alpha.log",
            "locator": None,
            "source": "test fixture",
            "evidence": "configured",
            "required": True,
            "readiness": "exists",
            "rotation": "unknown",
            "retention": "unknown",
        }
        value.update(overrides)
        return value

    def test_validates_file_directory_glob_delayed_shm_and_logical_sinks(self) -> None:
        outputs = [
            self.output(),
            self.output(kind="data", sink="directory", path="/var/lib/alpha", readiness="exists"),
            self.output(sink="glob", path="/var/log/alpha/*.log", readiness="matches"),
            self.output(path="/var/log/alpha/lazy.log", readiness="writable_parent"),
            self.output(kind="shared_memory", path="/dev/shm/alpha.progress"),
            self.output(sink="journald", path=None, locator="journalctl -u alpha.service", readiness="active_sink"),
            self.output(sink="syslog", path=None, locator="logger query for alpha", readiness="active_sink"),
        ]
        for index, output in enumerate(outputs):
            check_outputs.validate_output(index, output, {"alpha.service"})

    def test_rejects_recursive_or_unresolved_glob(self) -> None:
        with self.assertRaises(ValueError):
            check_outputs.validate_output(
                0, self.output(sink="glob", path="/var/log/**/alpha.log", readiness="matches"), {"alpha.service"}
            )
        with self.assertRaises(ValueError):
            check_outputs.validate_output(
                0, self.output(path="/var/log/$APP/alpha.log"), {"alpha.service"}
            )

    def test_required_failure_and_optional_warning_are_separate(self) -> None:
        outputs = [
            self.output(required=True),
            self.output(path="/var/log/alpha/optional.log", required=False),
        ]
        declared, failures, warnings = check_outputs.evaluate_declared(outputs, {}, {})
        self.assertFalse(declared[0]["ready"])
        self.assertEqual(len(failures), 1)
        self.assertEqual(len(warnings), 1)

    def test_journald_and_syslog_use_effective_systemd_sink(self) -> None:
        journald = self.output(
            sink="journald", path=None, locator="journalctl -u alpha.service", readiness="active_sink"
        )
        syslog = self.output(
            sink="syslog", path=None, locator="syslog query", readiness="active_sink"
        )
        self.assertEqual(
            check_outputs.readiness_state(
                journald, {},
                {"load_state": "loaded", "standard_output": "journal", "journal_query_available": "yes"},
            ),
            (True, "active"),
        )
        self.assertEqual(
            check_outputs.readiness_state(syslog, {}, {"load_state": "loaded", "standard_error": "syslog"}),
            (True, "active"),
        )

    def test_remote_script_base64_encodes_journal_availability(self) -> None:
        output = self.output(
            sink="journald", path=None, locator="journalctl -u alpha.service", readiness="active_sink"
        )
        script = check_outputs.remote_script([output], ["alpha.service"])
        self.assertIn("then printf '\\037'; b64 yes; else printf '\\037'; b64 no; fi", script)

    def test_glob_parser_caps_reported_matches_at_100(self) -> None:
        encoded_path = base64.b64encode(b"/var/log/alpha/alpha.log").decode()
        empty_metadata = "\x1f".join([encoded_path, "", "", "", "640", "1", "1", "", "", ""])
        lines = [f"0\x1fexists\x1f{empty_metadata}\x1fyes" for _ in range(100)]
        lines.append("0\x1fsummary\x1f\x1f\x1f\x1f\x1f\x1f101\x1f\x1f\x1f\x1f\x1fyes")
        result = check_outputs.parse_declared("\n".join(lines))[0]
        self.assertEqual(len(result["matches"]), 100)
        self.assertEqual(result["count"], 101)
        self.assertTrue(result["truncated"])

    def test_remote_fd_probe_filters_non_regular_and_read_only_descriptors(self) -> None:
        script = check_outputs.remote_fd_probe(["alpha.service"])
        self.assertIn('[ -f "$fd" ] || continue', script)
        self.assertIn("/dev/null", script)
        self.assertIn('access_mode=$((flags_value & 3))', script)
        self.assertIn('[ "$access_mode" -eq 1 ] || [ "$access_mode" -eq 2 ] || continue', script)
        self.assertNotIn("cat \"$target\"", script)

    def test_remote_shm_probe_reads_only_target_process_maps(self) -> None:
        script = check_outputs.remote_shm_map_probe(["alpha.service"])
        self.assertIn('done < "/proc/$pid/maps"', script)
        self.assertIn('case "$pathname" in (/dev/shm/*)', script)
        self.assertNotIn("find /dev/shm", script)
        self.assertNotIn('cat "$pathname"', script)

    def test_parse_shm_maps_preserves_deleted_path_and_permissions(self) -> None:
        def encoded(value: str) -> str:
            return base64.b64encode(value.encode()).decode()

        line = "\x1f".join(
            [
                "alpha.service", "100", encoded("/dev/shm/alpha.book (deleted)"), "rw-s",
                encoded("regular file"), encoded("alpha"), encoded("alpha"), "600", "4096", "123",
                encoded("/dev/shm"), encoded("tmpfs"), encoded("tmpfs"),
            ]
        )
        mapping = check_outputs.parse_shm_maps(line)[0]
        self.assertEqual(mapping["path"], "/dev/shm/alpha.book (deleted)")
        self.assertEqual(mapping["mapping_permissions"], "rw-s")
        self.assertEqual(mapping["size"], 4096)

    def test_shm_observations_prioritize_fd_and_deduplicate_per_service(self) -> None:
        descriptor = {
            "service": "alpha.service", "pid": 100, "path": "/dev/shm/alpha.book",
            "file_type": "regular file", "owner": "alpha", "group": "alpha", "mode": "600",
            "size": 4096, "mtime": 123, "mount_point": "/dev/shm", "device": "tmpfs",
            "filesystem": "tmpfs",
        }
        mappings = [
            {**descriptor, "pid": 101, "mapping_permissions": "r--s"},
            {**descriptor, "service": "beta.service", "pid": 200, "mapping_permissions": "rw-s"},
            {
                **descriptor, "path": "/dev/shm/gone (deleted)", "pid": 102,
                "mapping_permissions": "rw-s",
            },
            {**descriptor, "path": "/tmp/not-shm", "pid": 103, "mapping_permissions": "rw-s"},
        ]
        observations = check_outputs.collect_shm_observations([descriptor], mappings)
        by_key = {check_outputs.shm_observation_key(value): value for value in observations}
        alpha = by_key[("alpha.service", "/dev/shm/alpha.book")]
        self.assertEqual(alpha["status"], "observed_open_writable")
        self.assertEqual(len(alpha["runtime_evidence"]), 2)
        self.assertIn(("beta.service", "/dev/shm/alpha.book"), by_key)
        self.assertEqual(
            by_key[("alpha.service", "/dev/shm/gone")]["status"],
            "observed_mapped_deleted",
        )
        self.assertNotIn(("alpha.service", "/tmp/not-shm"), by_key)

    def test_shm_runtime_discovery_can_exclude_infrastructure_units(self) -> None:
        descriptors = [
            {"service": "alpha.service", "pid": 100, "path": "/dev/shm/alpha"},
            {"service": "alertd.service", "pid": 200, "path": "/dev/shm/alertd"},
        ]
        observations = check_outputs.collect_shm_observations(
            descriptors, [], {"alpha.service"}
        )
        self.assertEqual([value["service"] for value in observations], ["alpha.service"])

    def test_declared_shm_merges_runtime_evidence_without_duplicate_row(self) -> None:
        output = self.output(kind="shared_memory", path="/dev/shm/alpha.book")
        probe = {
            0: {
                "matches": [{"state": "exists", "path": "/dev/shm/alpha.book"}],
                "count": 1,
                "truncated": False,
                "writable": True,
            }
        }
        observation = {
            "service": "alpha.service", "pid": 100, "path": "/dev/shm/alpha.book",
            "source": "/proc/100/fd", "status": "observed_open_writable",
            "runtime_evidence": ["open_writable pid=100"],
        }
        declared, failures, _ = check_outputs.evaluate_declared([output], probe, {}, [observation])
        discovered = check_outputs.discover_outputs([output], {}, [], [observation])
        self.assertEqual(failures, [])
        self.assertEqual(declared[0]["runtime_evidence"], ["open_writable pid=100"])
        self.assertEqual(discovered, [])

    def test_undeclared_shm_is_optional_shared_memory_output(self) -> None:
        observation = {
            "service": "alpha.service", "pid": 100, "path": "/dev/shm/alpha.book",
            "source": "/proc/100/maps", "status": "observed_mapped",
            "runtime_evidence": ["mapped pid=100 permissions=rw-s"],
            "owner": "alpha", "group": "alpha", "mode": "600", "size": 4096, "mtime": 123,
            "mount_point": "/dev/shm", "device": "tmpfs", "filesystem": "tmpfs",
        }
        discovered = check_outputs.discover_outputs([], {}, [], [observation])
        self.assertEqual(discovered[0]["kind"], "shared_memory")
        self.assertFalse(discovered[0]["required"])
        self.assertEqual(discovered[0]["status"], "observed_mapped")

    def test_descriptor_discovery_deduplicates_declared_output(self) -> None:
        descriptor = {
            "service": "alpha.service", "pid": 100, "path": "/var/log/alpha/alpha.log",
            "file_type": "regular file", "owner": "alpha", "group": "alpha", "mode": "640",
            "size": 1, "mtime": 1, "mount_point": "/", "device": "/dev/root", "filesystem": "xfs",
        }
        self.assertEqual(check_outputs.discover_outputs([self.output()], {}, [descriptor]), [])

    def test_systemd_output_directories_are_reported_without_scanning(self) -> None:
        units = {
            "alpha.service": {
                "logs_directory": "alpha alpha-audit:compat",
                "state_directory": "alpha-state",
                "runtime_directory": "",
                "cache_directory": "",
                "standard_output": "null",
                "standard_error": "null",
            }
        }
        discovered = check_outputs.discover_systemd_directories([], units)
        self.assertEqual(
            {entry["path"] for entry in discovered},
            {"/var/log/alpha", "/var/log/alpha-audit", "/var/lib/alpha-state"},
        )
        self.assertTrue(all(entry["status"] == "configured_undeclared" for entry in discovered))

    def test_output_result_redacts_sensitive_locator(self) -> None:
        value = check_outputs.redact("viewer --token must-not-leak https://user:pass@example.test")
        self.assertNotIn("must-not-leak", value)
        self.assertNotIn("user:pass", value)

    def test_v3_uncovered_units_are_warnings(self) -> None:
        contract = fixture_contract_v3()
        contract["program_outputs"] = []
        with tempfile.TemporaryDirectory() as temporary_directory:
            known_hosts = Path(temporary_directory) / "known_hosts"
            known_hosts.write_text("fixture", encoding="utf-8")
            contract["target"]["known_hosts"] = str(known_hosts)
            _, outputs, _, uncovered = check_outputs.validate_inputs(
                fixture_snapshot(), contract, known_hosts
            )
        result = check_outputs.build_result(
            "postdeploy", fixture_snapshot(), outputs, {}, 0.1, uncovered
        )
        self.assertTrue(result["healthy"])
        self.assertEqual(len(result["failures"]), 0)
        self.assertEqual(len(result["warnings"]), 2)


class TestContextExportTests(unittest.TestCase):
    def build_evidence(self) -> dict[str, Any]:
        return export_test_context.build_evidence(
            fixture_snapshot(),
            fixture_snapshot(),
            fixture_contract_v3(),
            {"schema_version": 2, "phase": "postdeploy", "healthy": True, "clean": True, "warnings": [], "failures": []},
            fixture_output_result(),
            "succeeded",
            {"before": None, "after": None, "contract": None, "gate": None, "outputs": None},
        )

    def test_exports_versioned_standalone_context(self) -> None:
        evidence = self.build_evidence()

        self.assertEqual(evidence["schema_version"], 1)
        self.assertEqual(evidence["kind"], "deployment_test_context")
        self.assertEqual(evidence["subject"]["repositories"][0]["commit"], "a" * 40)
        self.assertEqual(evidence["subject"]["artifacts"][0]["sha256"], "c" * 64)
        self.assertTrue(evidence["runtime"]["health"]["healthy"])
        self.assertTrue(evidence["runtime"]["program_outputs"]["healthy"])

    def test_redacts_secrets_and_omits_deployment_actions(self) -> None:
        evidence = self.build_evidence()
        serialized = json.dumps(evidence, ensure_ascii=False)

        self.assertNotIn("must-not-leak", serialized)
        self.assertNotIn("webhook", serialized.lower())
        self.assertNotIn("access_token", serialized.lower())
        self.assertNotIn("signing_secret", serialized.lower())
        self.assertNotIn('"rollback"', serialized)
        self.assertNotIn('"changes"', serialized)
        self.assertEqual(evidence["key_config"][1]["value"], "<redacted>")

    def test_rejects_forbidden_credential_field_on_write(self) -> None:
        evidence = self.build_evidence()
        evidence["webhook_url"] = "https://example.invalid"
        with tempfile.TemporaryDirectory() as temporary_directory:
            with self.assertRaisesRegex(ValueError, "forbidden credential"):
                export_test_context.write_result(Path(temporary_directory) / "evidence.json", evidence)

    def test_aggregates_only_persistent_storage(self) -> None:
        snapshot = fixture_snapshot()
        snapshot["storage"]["filesystems"].append(
            {"source": "tmpfs", "target": "/dev/shm", "fstype": "tmpfs", "size": 999, "used": 999, "avail": 0}
        )
        summary = export_test_context.storage_summary(snapshot)
        self.assertEqual(summary["size"], 40 * 1024**3)


class ReportTests(unittest.TestCase):
    def test_network_table_groups_services_by_interface(self) -> None:
        rendered = render_report.render_network(fixture_snapshot())
        self.assertIn("| 网卡 | 服务 | 证据 | 依据 |", rendered)
        ens5_row = next(
            line
            for line in rendered.splitlines()
            if line.startswith("| ens5 |") and "alpha.service" in line
        )
        ens7_row = next(
            line
            for line in rendered.splitlines()
            if line.startswith("| ens7 |") and "| — | — | — |" in line
        )
        unknown_row = next(
            line for line in rendered.splitlines() if line.startswith("| unknown |")
        )
        self.assertIn("alpha.service", ens5_row)
        self.assertIn("inferred", ens5_row)
        self.assertNotIn("prepare.service", ens5_row)
        self.assertIn("| — | — | — |", ens7_row)
        self.assertIn("prepare.service", unknown_row)
        self.assertEqual(rendered.count("prepare.service"), 1)

    def test_cpu_table_shows_only_sampled_services(self) -> None:
        rendered = render_report.render_cpu(fixture_snapshot())
        self.assertIn("| CPU | Socket | Core | NUMA | 服务 |", rendered)
        self.assertNotIn("允许/配置服务", rendered)
        self.assertNotIn("采样实际服务", rendered)
        cpu_one_row = next(
            line for line in rendered.splitlines() if line.startswith("| 1 |")
        )
        inactive_row = next(
            line for line in rendered.splitlines() if line.startswith("| 未运行/不适用 |")
        )
        self.assertIn("alpha.service", cpu_one_row)
        self.assertIn("prepare.service", inactive_row)

    def test_capacity_summarizes_persistent_filesystems_without_mount_details(self) -> None:
        gibibyte = 1024**3
        before = fixture_snapshot()
        before["storage"]["filesystems"] = [
            {"source": "/dev/root", "target": "/", "fstype": "xfs", "size": 40 * gibibyte, "used": 20 * gibibyte, "avail": 20 * gibibyte},
            {"source": "/dev/data", "target": "/data", "fstype": "ext4", "size": 100 * gibibyte, "used": 25 * gibibyte, "avail": 75 * gibibyte},
            {"source": "/dev/data[/shared]", "target": "/srv/data", "fstype": "ext4", "size": 100 * gibibyte, "used": 25 * gibibyte, "avail": 75 * gibibyte},
            {"source": "tmpfs", "target": "/dev/shm", "fstype": "tmpfs", "size": 8 * gibibyte, "used": gibibyte, "avail": 7 * gibibyte},
            {"source": "overlay", "target": "/var/lib/containers", "fstype": "overlay", "size": 40 * gibibyte, "used": 20 * gibibyte, "avail": 20 * gibibyte},
        ]
        after = copy.deepcopy(before)
        after["storage"]["filesystems"][1].update({"used": 30 * gibibyte, "avail": 70 * gibibyte})
        after["storage"]["filesystems"][2].update({"used": 30 * gibibyte, "avail": 70 * gibibyte})
        capacity = render_report.render_capacity(before, after)
        self.assertIn("持久化文件系统汇总", capacity)
        self.assertIn("140.00 GiB", capacity)
        self.assertIn("45.00 GiB", capacity)
        self.assertIn("50.00 GiB", capacity)
        self.assertIn("90.00 GiB", capacity)
        self.assertIn("35.7%", capacity)
        self.assertNotIn("挂载点", capacity)
        self.assertNotIn("/data", capacity)
        self.assertNotIn("/dev/shm", capacity)

    def test_report_includes_all_services_and_complete_key_config(self) -> None:
        snapshot = fixture_snapshot()
        contract = fixture_contract()
        gate = {"phase": "postdeploy", "healthy": True, "polls": [{"reasons": []}]}
        template = (SKILL_ROOT / "assets" / "report-template.md").read_text(encoding="utf-8")
        report = render_report.build_report("succeeded", snapshot, snapshot, contract, gate, template)
        self.assertIn("alpha.service", report)
        self.assertIn("prepare.service", report)
        self.assertIn("未运行/不适用", report)
        self.assertIn("git@example:team/alpha.git", report)
        self.assertNotIn("<redacted>", report)
        self.assertIn("must-not-leak", report)
        self.assertIn("部署复现流程", report)
        self.assertIn("AWS ENI", report)
        self.assertIn("程序产出未记录", report)
        self.assertNotIn("Alertd 告警投递", report)
        self.assertIn("Alertd Signing Secret", report)
        self.assertIn("无法确认（投递证据未提供）", report)

    def test_report_merges_complete_alertd_credentials_into_key_config(self) -> None:
        snapshot = fixture_snapshot()
        template = (SKILL_ROOT / "assets" / "report-template.md").read_text(encoding="utf-8")
        delivery = fixture_delivery_evidence("full/token value", "signing-secret-value")
        report = render_report.build_report(
            "succeeded",
            snapshot,
            snapshot,
            fixture_contract_v3(),
            {},
            template,
            fixture_output_result(),
            delivery,
        )
        self.assertIn(
            "https://oapi.dingtalk.com/robot/send?access_token=full%2Ftoken%20value",
            report,
        )
        self.assertIn("ALERTD_TEST_SECRET", report)
        self.assertIn("signing-secret-value", report)
        self.assertIn("## 配置", report)
        self.assertNotIn("## Alertd 告警投递", report)
        self.assertNotIn("timestamp=", report)
        self.assertNotIn("sign=", report)

    def test_report_preserves_multiline_private_key_and_sensitive_commands(self) -> None:
        snapshot = fixture_snapshot()
        contract = fixture_contract_v3()
        private_key = "-----BEGIN PRIVATE KEY-----\nprivate-material\n-----END PRIVATE KEY-----"
        contract["key_config"].append(
            {"name": "tls.private_key", "source": "/etc/alpha/key.pem", "value": private_key}
        )
        contract["repositories"][0]["url"] = "https://user:repo-password@example.test/repo.git"
        contract["changes"][0]["rollback"] = "restore --password rollback-password"
        contract["reproduce"] = ["deploy --token reproduce-token"]
        template = (SKILL_ROOT / "assets" / "report-template.md").read_text(encoding="utf-8")
        report = render_report.build_report(
            "succeeded", snapshot, snapshot, contract, {}, template
        )
        self.assertIn("private-material", report)
        self.assertIn("https://user:repo-password@example.test/repo.git", report)
        self.assertIn("restore --password rollback-password", report)
        self.assertIn("deploy --token reproduce-token", report)
        self.assertNotIn("<redacted>", report)

    def test_historical_delivery_evidence_marks_secret_unavailable(self) -> None:
        delivery = fixture_delivery_evidence()
        delivery["schema_version"] = 1
        delivery.pop("signing_secret")
        rendered = render_report.render_key_config(fixture_contract_v3(), delivery)
        self.assertIn("无法确认（历史 evidence 未记录原值）", rendered)

    def test_unavailable_v2_delivery_evidence_renders_without_failure(self) -> None:
        delivery = fixture_delivery_evidence()
        delivery.update(
            {
                "webhook_url": None,
                "signing_secret": None,
                "signing_secret_present": None,
                "status": "unavailable",
                "verified": False,
            }
        )
        rendered = render_report.render_key_config(fixture_contract_v3(), delivery)
        self.assertIn("无法确认", rendered)

    def test_v2_report_uses_seven_column_key_output_table(self) -> None:
        snapshot = fixture_snapshot()
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        gate = {"phase": "postdeploy", "healthy": True, "polls": [{"reasons": []}]}
        template = (SKILL_ROOT / "assets" / "report-template.md").read_text(encoding="utf-8")
        render_report.validate_contract(contract)
        report = render_report.build_report(
            "succeeded", snapshot, snapshot, contract, gate, template, output_result
        )
        self.assertIn("## 程序产出", report)
        self.assertIn("/var/log/alpha/alpha.log", report)
        self.assertIn("journalctl -u alertd.service", report)
        self.assertIn(
            "| 服务 | 类型 / Sink | 路径 / 入口 | 查询命令 | 来源 / 证据 | "
            "必需 / 状态 | 大小 / 轮转 / 保留 |",
            report,
        )
        self.assertIn("lnav /var/log/alpha/alpha.log", report)
        self.assertIn("journalctl -u alertd.service \\| lnav", report)
        self.assertIn("/etc/logrotate.d/alpha", report)
        self.assertIn("4.00 KiB", report)
        self.assertNotIn("Owner / Mode", report)
        self.assertNotIn("大小 / mtime", report)
        self.assertNotIn("挂载点", report)
        self.assertNotIn("{{program_outputs}}", report)

    def test_log_query_commands_shell_quote_paths_and_globs(self) -> None:
        cases = [
            ("/var/log/alpha/current.log", "lnav /var/log/alpha/current.log"),
            ("/var/log/alpha", "lnav /var/log/alpha"),
            ("/var/log/alpha logs", "lnav '/var/log/alpha logs'"),
            ("/var/log/alpha/*.log", "lnav '/var/log/alpha/*.log'"),
        ]
        for path, expected in cases:
            with self.subTest(path=path):
                entry = {"kind": "log", "path": path, "locator": None}
                self.assertEqual(
                    render_report.output_query_command(entry, []), expected
                )

    def test_log_query_command_wraps_locator_once(self) -> None:
        entry = {"kind": "log", "path": None, "locator": "journalctl -u alpha.service"}
        self.assertEqual(
            render_report.output_query_command(entry, []),
            "journalctl -u alpha.service | lnav",
        )
        for locator in (
            "lnav /var/log/alpha.log",
            "journalctl -u alpha.service | /usr/bin/lnav",
        ):
            with self.subTest(locator=locator):
                entry["locator"] = locator
                self.assertEqual(render_report.output_query_command(entry, []), locator)
        self.assertEqual(
            render_report.output_query_command(
                {"kind": "log", "path": None, "locator": None}, []
            ),
            "—",
        )

    def test_non_log_query_command_uses_only_locator(self) -> None:
        entry = {"kind": "shared_memory", "path": "/dev/shm/alpha", "locator": None}
        self.assertEqual(render_report.output_query_command(entry, []), "—")
        entry["locator"] = "inspect-alpha-shm --name alpha"
        self.assertEqual(
            render_report.output_query_command(entry, []),
            "inspect-alpha-shm --name alpha",
        )

    def test_report_restores_raw_declared_output_locator_from_contract(self) -> None:
        contract = fixture_contract_v2()
        contract["program_outputs"][1]["locator"] = (
            "journal-viewer --token output-token --unit alertd.service"
        )
        output_result = fixture_output_result()
        output_result["declared"][1]["locator"] = (
            "journal-viewer --token <redacted> --unit alertd.service"
        )
        rendered = render_report.render_program_outputs(contract, output_result)
        self.assertIn("output-token", rendered)
        self.assertNotIn("<redacted>", rendered)

    def test_report_summarizes_healthy_runtime_shm(self) -> None:
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        output_result["discovered"].append(
            {
                "service": "alpha.service", "kind": "shared_memory", "sink": "file",
                "path": "/dev/shm/alpha.book (deleted)", "locator": None,
                "source": "/proc/100/maps", "evidence": "observed", "required": False,
                "readiness": "exists", "rotation": "unknown", "retention": "unknown",
                "status": "observed_mapped_deleted",
                "runtime_evidence": ["mapped pid=100 permissions=rw-s"],
                "matches": [
                    {
                        "path": "/dev/shm/alpha.book (deleted)", "owner": "alpha",
                        "group": "alpha", "mode": "600", "size": 4096, "mtime": 1786579200,
                        "mount_point": "/dev/shm",
                    }
                ],
            }
        )
        rendered = render_report.render_program_outputs(contract, output_result)
        self.assertIn("健康运行时产出 1 项按 1 个服务汇总", rendered)
        self.assertIn("SHM 1", rendered)
        self.assertIn("/dev/shm/alpha.book (deleted)", rendered)
        self.assertNotIn("observed_mapped_deleted", rendered)
        self.assertNotIn("mapped pid=100", rendered)

    def test_report_keeps_declared_and_abnormal_outputs_in_key_details(self) -> None:
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        output_result["discovered"] = [
            {
                "service": "alpha.service", "kind": "data", "sink": "directory",
                "path": "/var/lib/alpha", "source": "systemd StateDirectory",
                "evidence": "configured", "required": False, "ready": None,
                "status": "configured_undeclared", "rotation": "unknown",
                "retention": "unknown", "matches": [],
            },
            {
                "service": "alpha.service", "kind": "dump", "sink": "file",
                "path": "/var/lib/alpha/core.dump", "source": "runtime check",
                "evidence": "observed", "required": False, "ready": False,
                "status": "missing", "rotation": "unknown", "retention": "unknown",
                "matches": [],
            },
        ]
        rendered = render_report.render_program_outputs(contract, output_result)
        self.assertIn("关键详情 4 项", rendered)
        self.assertIn("/var/lib/alpha", rendered)
        self.assertIn("configured_undeclared", rendered)
        self.assertIn("/var/lib/alpha/core.dump", rendered)
        self.assertIn("missing", rendered)
        self.assertNotIn("健康运行时产出汇总", rendered)

    def test_report_aggregates_glob_matches_into_one_key_row(self) -> None:
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        contract["program_outputs"][0].update(
            {"sink": "glob", "path": "/var/log/alpha/*.log", "readiness": "matches"}
        )
        output_result["declared"][0].update(
            {
                "sink": "glob", "path": "/var/log/alpha/*.log", "status": "matches",
                "match_count": 3,
                "matches": [
                    {"path": f"/var/log/alpha/{index}.log", "size": 1024}
                    for index in range(3)
                ],
            }
        )
        rendered = render_report.render_program_outputs(contract, output_result)
        glob_rows = [
            line for line in rendered.splitlines() if "/var/log/alpha/*.log" in line
        ]
        self.assertEqual(len(glob_rows), 1)
        self.assertIn("lnav '/var/log/alpha/*.log'", glob_rows[0])
        self.assertIn("3 个匹配 / 3.00 KiB", rendered)
        self.assertNotIn("/var/log/alpha/0.log", rendered)

    def test_report_summarizes_multi_pid_shm_evidence_without_pid_values(self) -> None:
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        output_result["declared"].append(
            {
                "service": "alpha.service", "kind": "shared_memory", "sink": "file",
                "path": "/dev/shm/alpha.book", "source": "application config",
                "evidence": "configured", "required": True, "ready": True,
                "status": "exists", "rotation": "unknown", "retention": "unknown",
                "runtime_evidence": [
                    "mapped pid=100 permissions=r--s", "mapped pid=101 permissions=rw-s",
                    "mapped pid=101 permissions=rw-s", "open_writable pid=101 fd=9",
                ],
                "matches": [{"path": "/dev/shm/alpha.book", "size": 4096}],
            }
        )
        rendered = render_report.render_program_outputs(contract, output_result)
        self.assertIn("映射进程 2 个，权限 r--s/rw-s；可写 FD 1 个", rendered)
        self.assertNotIn("pid=100", rendered)
        self.assertNotIn("pid=101", rendered)

    def test_report_compacts_high_cardinality_outputs_without_mutating_result(self) -> None:
        contract = fixture_contract_v2()
        output_result = fixture_output_result()
        discovered = []
        for index in range(300):
            discovered.append(runtime_output("alpha.service", f"/dev/hugepages/rte_map_{index}", 2 * 1024**2))
        for index in range(60):
            discovered.append(runtime_output("alpha.service", f"/run/dpdk/rte/file_{index}", 1024))
        for index in range(10):
            discovered.append(
                runtime_output(
                    "alpha.service", f"/dev/shm/alpha_{index}", 4096,
                    kind="shared_memory", status="observed_mapped",
                )
            )
        discovered.append(runtime_output("beta.service", "/var/log/beta/runtime.log", 2048))
        output_result["discovered"] = discovered
        original = copy.deepcopy(output_result)
        rendered = render_report.render_program_outputs(contract, output_result)
        self.assertEqual(output_result, original)
        self.assertIn("健康运行时产出 371 项按 2 个服务汇总", rendered)
        self.assertIn("Hugepage 300", rendered)
        self.assertIn("DPDK 60", rendered)
        self.assertIn("SHM 10", rendered)
        self.assertIn("/dev/hugepages/*", rendered)
        self.assertIn("/run/dpdk/*", rendered)
        self.assertNotIn("rte_map_299", rendered)
        self.assertNotIn("file_59", rendered)

    def test_representative_paths_are_limited_to_two_per_service(self) -> None:
        entries = [
            runtime_output("alpha.service", "/var/log/alpha/a.log", 1),
            runtime_output("alpha.service", "/var/lib/alpha/data.bin", 1, kind="data"),
            runtime_output("alpha.service", "/dev/shm/alpha", 1, kind="shared_memory"),
        ]
        rendered = render_report.render_runtime_output_summary(entries)
        alpha_row = next(line for line in rendered.splitlines() if line.startswith("| alpha.service"))
        self.assertIn("/var/log/alpha/a.log", alpha_row)
        self.assertIn("/var/lib/alpha/data.bin", alpha_row)
        self.assertNotIn("/dev/shm/alpha", alpha_row)

    def test_v2_contract_requires_alertd_output_coverage(self) -> None:
        contract = fixture_contract_v2()
        contract["program_outputs"] = contract["program_outputs"][:1]
        with self.assertRaises(ValueError):
            render_report.validate_contract(contract)

    def test_v3_contract_rejects_mode_and_allows_partial_output_coverage(self) -> None:
        contract = fixture_contract_v3()
        contract["program_outputs"] = contract["program_outputs"][:1]
        render_report.validate_contract(contract)
        contract["mode"] = "auto"
        with self.assertRaises(ValueError):
            render_report.validate_contract(contract)

    def test_v3_report_omits_mode_and_reports_automatic_execution(self) -> None:
        snapshot = fixture_snapshot()
        contract = fixture_contract_v3()
        template = (SKILL_ROOT / "assets" / "report-template.md").read_text(encoding="utf-8")
        gate = {
            "schema_version": 2, "phase": "postdeploy", "healthy": True,
            "baseline_clean": False, "failures": [], "warnings": [],
            "inherited_warnings": [
                {"code": "collector_failures", "subject": "alpha", "message": "existing issue"}
            ], "polls": [],
        }
        report = render_report.build_report(
            "succeeded", snapshot, snapshot, contract, gate, template, fixture_output_result()
        )
        self.assertNotIn("**模式：**", report)
        self.assertIn("**自动执行：** 成功", report)
        self.assertIn("部署前基线：** 存在既有警告", report)
        self.assertIn("existing issue", report)

    def test_renderer_cli_accepts_outputs_result(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            inputs = {
                "before.json": fixture_snapshot(),
                "after.json": fixture_snapshot(),
                "contract.json": fixture_contract_v2(),
                "gate.json": {"phase": "postdeploy", "healthy": True, "polls": [{"reasons": []}]},
                "outputs.json": fixture_output_result(),
                "delivery.json": fixture_delivery_evidence("terminal-private-token"),
            }
            for name, value in inputs.items():
                (root / name).write_text(json.dumps(value), encoding="utf-8")
            result = subprocess.run(
                [
                    sys.executable,
                    str(SKILL_ROOT / "scripts" / "render_report.py"),
                    "--before", str(root / "before.json"),
                    "--after", str(root / "after.json"),
                    "--contract", str(root / "contract.json"),
                    "--gate", str(root / "gate.json"),
                    "--outputs", str(root / "outputs.json"),
                    "--alertd-delivery", str(root / "delivery.json"),
                    "--status", "succeeded",
                    "--output", str(root / "report.md"),
                ],
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            report = (root / "report.md").read_text(encoding="utf-8")
            self.assertIn("/var/log/alpha/alpha.log", report)
            self.assertIn("terminal-private-token", report)
            self.assertIn("trusted-signing-secret", report)
            self.assertIn("outputs=passed", result.stdout)
            self.assertIn("delivery=verified", result.stdout)
            self.assertNotIn("terminal-private-token", result.stdout)
            self.assertNotIn("terminal-private-token", result.stderr)
            self.assertNotIn("trusted-signing-secret", result.stdout)
            self.assertNotIn("trusted-signing-secret", result.stderr)

    def test_report_is_written_with_mode_0600(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory) / "report.md"
            render_report.write_report("trusted-secret\n", output)
            self.assertEqual(output.stat().st_mode & 0o777, 0o600)
            self.assertEqual(output.read_text(encoding="utf-8"), "trusted-secret\n")

    def test_auto_contract_rejects_irreversible_change(self) -> None:
        contract = fixture_contract()
        contract["irreversible_changes"] = ["database migration"]
        with self.assertRaises(ValueError):
            render_report.validate_contract(contract)

    def test_contract_rejects_short_commit(self) -> None:
        contract = copy.deepcopy(fixture_contract())
        contract["repositories"][0]["commit"] = "main"
        with self.assertRaises(ValueError):
            render_report.validate_contract(contract)


class ReportBundleTests(unittest.TestCase):
    def remote_sections(self, source_path: str, content: bytes) -> dict[str, str]:
        return {
            "status": "captured",
            "resolved_path": base64.b64encode(source_path.encode()).decode(),
            "symlink_target": "",
            "owner": "root",
            "group": "root",
            "mode": "600",
            "content": base64.b64encode(content).decode(),
        }

    def args(
        self,
        root: Path,
        contract_path: Path,
        output_dir: Path,
        test_context: Path | None = None,
    ) -> argparse.Namespace:
        return argparse.Namespace(
            before=root / "before.json",
            after=root / "after.json",
            contract=contract_path,
            gate=root / "gate.json",
            outputs=root / "outputs.json",
            alertd_delivery=root / "delivery.json",
            test_context=test_context,
            status="succeeded",
            template=SKILL_ROOT / "assets" / "report-template.md",
            output_dir=output_dir,
            verbose=False,
        )

    def write_inputs(self, root: Path) -> Path:
        known_hosts = root / "known_hosts"
        known_hosts.write_text("fixture\n", encoding="utf-8")
        contract = fixture_contract_v4(str(known_hosts))
        values = {
            "before.json": fixture_snapshot(),
            "after.json": fixture_snapshot(),
            "contract.json": contract,
            "gate.json": {"schema_version": 2, "phase": "postdeploy", "healthy": True},
            "outputs.json": fixture_output_result(),
            "delivery.json": fixture_delivery_evidence(
                "bundle-token", "bundle-signing-secret"
            ),
        }
        for name, value in values.items():
            (root / name).write_text(json.dumps(value), encoding="utf-8")
        return root / "contract.json"

    def test_v4_contract_requires_safe_configuration_paths_and_systemd_coverage(self) -> None:
        contract = fixture_contract_v4()
        render_report.validate_contract(contract)
        contract["configurations"][0]["package_path"] = "../alpha.service"
        with self.assertRaisesRegex(ValueError, "safe relative path"):
            render_report.validate_contract(contract)

        contract = fixture_contract_v4()
        contract["configurations"] = [
            value
            for value in contract["configurations"]
            if value["service"] != "alertd.service"
        ]
        with self.assertRaisesRegex(ValueError, "alertd.service"):
            render_report.validate_contract(contract)

    def test_builds_atomic_bundle_with_native_and_generated_configuration(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            contract_path = self.write_inputs(root)
            test_context = root / "test-context.json"
            test_context.write_text('{"schema_version": 1}\n', encoding="utf-8")
            output_dir = root / "20260826-081530Z-trade-sg-deploy"
            files = {
                "/etc/systemd/system/alpha.service": b"[Service]\nExecStart=/opt/alpha\n",
                "/etc/systemd/system/alertd.service": b"[Service]\nExecStart=/opt/alertd\n",
                "/etc/alpha/alpha.toml": b'token = "native-secret"\n',
            }

            def run_remote(
                _contract: dict[str, Any], _known_hosts: Path, script: str
            ) -> tuple[dict[str, str], float]:
                source_path = next(path for path in files if path in script)
                return self.remote_sections(source_path, files[source_path]), 0.01

            with mock.patch.object(
                build_report_bundle, "run_remote", side_effect=run_remote
            ):
                result = build_report_bundle.build_bundle(
                    self.args(root, contract_path, output_dir, test_context)
                )

            self.assertEqual(result, output_dir.resolve())
            self.assertEqual(output_dir.stat().st_mode & 0o777, 0o700)
            self.assertEqual((output_dir / "config").stat().st_mode & 0o777, 0o700)
            self.assertEqual((output_dir / "REPORT.md").stat().st_mode & 0o777, 0o600)
            self.assertEqual(
                (output_dir / "scripts/reproduce.sh").stat().st_mode & 0o777,
                0o700,
            )
            self.assertEqual(
                (output_dir / "config/application/alpha.toml").read_bytes(),
                files["/etc/alpha/alpha.toml"],
            )
            runtime = json.loads(
                (output_dir / "config/generated/alpha.runtime.json").read_text()
            )
            self.assertEqual(runtime["argv"][-1], "cli-secret")
            delivery = json.loads(
                (output_dir / "config/generated/alertd-delivery.json").read_text()
            )
            self.assertEqual(delivery["signing_secret"], "bundle-signing-secret")

            report = (output_dir / "REPORT.md").read_text(encoding="utf-8")
            self.assertIn("## 配置", report)
            self.assertIn("config/application/alpha.toml", report)
            self.assertIn("scripts/reproduce.sh", report)
            self.assertNotIn("cli-secret", report)
            self.assertNotIn("bundle-signing-secret", report)
            self.assertNotIn("## 关键配置", report)

            manifest = json.loads(
                (output_dir / "manifest.json").read_text(encoding="utf-8")
            )
            self.assertEqual(manifest["schema_version"], 1)
            package_paths = {
                entry["package_path"] for entry in manifest["entries"]
            }
            self.assertTrue(
                {
                    "evidence/deployment-contract.json",
                    "evidence/host-before.json",
                    "evidence/host-after.json",
                    "evidence/final-gate.json",
                    "evidence/final-outputs.json",
                    "evidence/deployment-evidence.json",
                }.issubset(package_paths)
            )
            frozen_contract = json.loads(
                (output_dir / "evidence/deployment-contract.json").read_text()
            )
            self.assertEqual(
                frozen_contract["configurations"][-1]["content"]["argv"][-1],
                "cli-secret",
            )
            self.assertTrue(
                all(entry["sha256"] for entry in manifest["entries"])
            )
            build_report_bundle.verify_checksums(output_dir)
            self.assertFalse(any(root.glob(f".{output_dir.name}.*")))

    def test_required_configuration_failure_leaves_no_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            contract_path = self.write_inputs(root)
            output_dir = root / "20260826-081530Z-trade-sg-deploy"
            with mock.patch.object(
                build_report_bundle,
                "run_remote",
                return_value=({"status": "missing"}, 0.01),
            ):
                with self.assertRaisesRegex(ValueError, "required configuration"):
                    build_report_bundle.build_bundle(
                        self.args(root, contract_path, output_dir)
                    )
            self.assertFalse(output_dir.exists())
            self.assertFalse(any(root.glob(f".{output_dir.name}.*")))


class ReportBundlePublicationTests(unittest.TestCase):
    def write_bundle(self, root: Path) -> tuple[Path, dict[str, Any], Path]:
        known_hosts = root / "known_hosts"
        known_hosts.write_text("fixture\n", encoding="utf-8")
        contract = fixture_contract_v4(str(known_hosts))
        bundle = root / "20260827-010203Z-trade-sg-deploy"
        bundle.mkdir()
        (bundle / "REPORT.md").write_text("# fixture\n", encoding="utf-8")
        manifest = {
            "schema_version": 1,
            "kind": "deployment_report_bundle",
            "target": {"host": "deploy.example", "user": "root", "port": 22},
            "report": "REPORT.md",
            "entries": [],
        }
        (bundle / "manifest.json").write_text(
            json.dumps(manifest), encoding="utf-8"
        )
        build_report_bundle.write_checksums(bundle)
        contract_path = root / "contract.json"
        contract_path.write_text(json.dumps(contract), encoding="utf-8")
        return bundle, contract, contract_path

    def test_validates_complete_bundle_and_rejects_unlisted_file(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            bundle, contract, _ = self.write_bundle(root)
            result = publish_report_bundle.validate_bundle(bundle, contract)
            self.assertEqual(result["name"], bundle.name)
            self.assertRegex(result["checksum_manifest_sha256"], r"^[0-9a-f]{64}$")

            (bundle / "unlisted.txt").write_text("unexpected", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "coverage"):
                publish_report_bundle.validate_bundle(bundle, contract)

            archive_path = root / f"{bundle.name}.tar.gz"
            with tarfile.open(archive_path, mode="w:gz") as archive_file:
                archive_file.add(bundle, arcname=bundle.name)
            with self.assertRaisesRegex(ValueError, "coverage"):
                publish_report_bundle.validate_archive(archive_path, bundle.name)

    def test_remote_scripts_verify_before_atomic_publish_and_archive(self) -> None:
        bundle_name = "20260827-010203Z-trade-sg-deploy"
        upload = publish_report_bundle.upload_script(
            "/var/lib/deploy/reports", bundle_name
        )
        self.assertIn("tar --no-same-owner -xpf -", upload)
        self.assertIn("sha256sum -c", upload)
        self.assertIn('mv -- "$candidate" "$final"', upload)

        archive = publish_report_bundle.archive_script(
            "/var/lib/deploy/reports", bundle_name, "a" * 64
        )
        self.assertIn("-czf", archive)
        self.assertIn("-xOzf", archive)
        self.assertIn("expected_manifest_sha256", archive)
        self.assertIn('mv -- "$temporary" "$archive"', archive)
        for script in (
            publish_report_bundle.probe_script(
                "/var/lib/deploy/reports", bundle_name
            ),
            upload,
            archive,
        ):
            syntax = subprocess.run(
                ["bash", "-n"], input=script, text=True, capture_output=True
            )
            self.assertEqual(syntax.returncode, 0, syntax.stderr)

    def test_publication_uploads_missing_bundle_then_downloads_archive(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            bundle_dir, contract, contract_path = self.write_bundle(root)
            bundle = publish_report_bundle.validate_bundle(bundle_dir, contract)
            remote_archive = f"/var/lib/deploy/reports/{bundle['name']}.tar.gz"
            local_archive = root / "downloads" / f"{bundle['name']}.tar.gz"
            args = argparse.Namespace(
                bundle_dir=bundle_dir,
                contract=contract_path,
                local_dir=root / "downloads",
                timeout_seconds=1800,
                verbose=False,
            )
            uploaded = {
                "status": "uploaded",
                "checksum_manifest_sha256": bundle["checksum_manifest_sha256"],
            }
            archive = {
                "path": remote_archive,
                "sha256": "b" * 64,
                "size": 123,
                "status": "created",
            }
            with (
                mock.patch.object(
                    publish_report_bundle,
                    "probe_remote_bundle",
                    return_value={"status": "missing"},
                ),
                mock.patch.object(
                    publish_report_bundle, "upload_bundle", return_value=uploaded
                ) as upload,
                mock.patch.object(
                    publish_report_bundle,
                    "archive_remote_bundle",
                    return_value=archive,
                ),
                mock.patch.object(
                    publish_report_bundle,
                    "download_remote_archive",
                    return_value=local_archive,
                ),
            ):
                result = publish_report_bundle.publish_and_download(args)

            upload.assert_called_once()
            self.assertEqual(result["remote_archive"], remote_archive)
            self.assertEqual(result["local_archive"], str(local_archive))
            self.assertEqual(result["archive_sha256"], "b" * 64)

    def test_download_is_private_atomic_and_hash_verified(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            bundle, _, _ = self.write_bundle(root)
            source_archive = root / f"{bundle.name}.tar.gz"
            with tarfile.open(source_archive, mode="w:gz") as archive_file:
                archive_file.add(bundle, arcname=bundle.name)
            content = source_archive.read_bytes()
            archive = {
                "path": f"/var/lib/deploy/reports/{bundle.name}.tar.gz",
                "sha256": publish_report_bundle.hashlib.sha256(content).hexdigest(),
                "size": len(content),
                "bundle_name": bundle.name,
            }
            config = {
                "host": "deploy.example",
                "user": "root",
                "port": 22,
                "known_hosts": root / "known_hosts",
                "timeout_seconds": 1800,
            }

            def download(*_args: Any, **kwargs: Any) -> subprocess.CompletedProcess[bytes]:
                kwargs["stdout"].write(content)
                return subprocess.CompletedProcess([], 0, b"", b"")

            with mock.patch.object(
                publish_report_bundle.subprocess, "run", side_effect=download
            ):
                result = publish_report_bundle.download_remote_archive(
                    config, archive, root / "downloads"
                )

            self.assertEqual(result.read_bytes(), content)
            self.assertEqual(result.stat().st_mode & 0o777, 0o600)
            self.assertFalse(any((root / "downloads").glob("*.partial")))

            mismatched = {**archive, "sha256": "0" * 64}
            result.unlink()
            with (
                mock.patch.object(
                    publish_report_bundle.subprocess, "run", side_effect=download
                ),
                self.assertRaisesRegex(ValueError, "SHA-256"),
            ):
                publish_report_bundle.download_remote_archive(
                    config, mismatched, root / "downloads"
                )
            self.assertFalse(any((root / "downloads").glob("*.partial")))


if __name__ == "__main__":
    unittest.main()
