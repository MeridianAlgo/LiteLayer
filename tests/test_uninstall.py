"""Removing LiteLayer from the machine.

The endpoint is irreversible, so the gates matter more than the happy path: a
session alone must not be enough, and neither must a session plus a stray click.
The uninstaller script is checked separately for the one mistake it must never
make — deleting a directory that still has a drive mounted on it.
"""
import re
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

UNINSTALL_SH = Path(__file__).resolve().parent.parent / "installer" / "uninstall.sh"


@pytest.fixture
def client(tmp_config, admin_credentials, monkeypatch):
    from app import main
    # Never launch the real uninstaller from a test.
    calls = []
    monkeypatch.setattr(main, "_uninstall_worker", lambda: calls.append("launched"))
    monkeypatch.setattr(main, "UNINSTALL_SCRIPT", str(UNINSTALL_SH))
    c = TestClient(main.app, raise_server_exceptions=True)
    c.post("/api/login", json=admin_credentials)
    c.launched = calls
    return c


def test_requires_authentication(tmp_config, admin_credentials):
    from app.main import app
    anon = TestClient(app)
    r = anon.post("/api/system/uninstall",
                  json={"password": "testpassword123", "confirm": "REMOVE LITELAYER"})
    assert r.status_code == 401


def test_requires_the_password(client, admin_credentials):
    r = client.post("/api/system/uninstall",
                    json={"password": "wrong", "confirm": "REMOVE LITELAYER"})
    assert r.status_code == 401
    assert not client.launched


def test_requires_the_typed_phrase(client, admin_credentials):
    """A signed-in session with the right password is still not enough: the
    phrase is what separates this from a misclick."""
    for confirm in ("", "yes", "remove", "REMOVE LITELAYR"):
        r = client.post("/api/system/uninstall",
                        json={"password": admin_credentials["password"], "confirm": confirm})
        assert r.status_code == 400, confirm
        assert "REMOVE LITELAYER" in r.json()["detail"]
    assert not client.launched


def test_removes_when_all_three_gates_pass(client, admin_credentials):
    r = client.post("/api/system/uninstall",
                    json={"password": admin_credentials["password"],
                          "confirm": "remove litelayer"})   # case-insensitive
    assert r.status_code == 200
    assert r.json()["status"] == "removing"
    assert client.launched == ["launched"]


def test_missing_script_is_reported_not_ignored(client, admin_credentials, monkeypatch):
    from app import main
    monkeypatch.setattr(main, "UNINSTALL_SCRIPT", "/nonexistent/uninstall.sh")
    r = client.post("/api/system/uninstall",
                    json={"password": admin_credentials["password"],
                          "confirm": "REMOVE LITELAYER"})
    assert r.status_code == 500
    assert not client.launched


def test_uninstall_is_audited(client, admin_credentials):
    from app import audit
    client.post("/api/system/uninstall",
                json={"password": admin_credentials["password"], "confirm": "REMOVE LITELAYER"})
    assert any(e["event"] == "system.uninstall" for e in audit.recent())


# ── The script itself ─────────────────────────────────────────────────────────
# Static checks, because the destructive path can't be exercised for real. These
# encode the properties the script exists to guarantee.

def test_script_never_recursively_deletes_the_mount_root():
    """The one unrecoverable mistake: `rm -rf` on a path with a drive mounted on
    it deletes the user's files, not a mountpoint. Mountpoints are removed with
    rmdir, which refuses anything non-empty."""
    body = UNINSTALL_SH.read_text(encoding="utf-8")
    for line in body.splitlines():
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        if re.search(r"\brm\s+-rf\b", stripped):
            assert "MOUNT_ROOT" not in stripped, f"rm -rf on the mount root: {stripped}"
            assert "/srv" not in stripped, f"rm -rf under /srv: {stripped}"
    assert "rmdir" in body, "mountpoints must be removed with rmdir, not rm -rf"


def test_script_aborts_while_anything_is_still_mounted():
    body = UNINSTALL_SH.read_text(encoding="utf-8")
    assert "findmnt" in body, "the script must check for live mounts"
    # There is a hard stop between the unmount attempt and any deletion.
    check = body.index("STILL=")
    delete = body.index("find \"$MOUNT_ROOT\"")
    assert check < delete, "the mounted-check must come before mountpoint removal"
    assert "die" in body[check:delete], "a still-mounted drive must abort, not warn"


def test_script_leaves_shared_system_packages_alone():
    """Caddy, python and any VPN may serve things that have nothing to do with
    LiteLayer, so removing them is opt-in rather than assumed."""
    body = UNINSTALL_SH.read_text(encoding="utf-8")
    assert "apt-get remove" not in body and "apt remove" not in body
    assert "--purge-caddy" in body


def test_script_removes_generated_program_units():
    """Imported programs get a unit each, so they are discovered rather than
    hardcoded; leaving them behind would leave dead units enabled at boot."""
    body = UNINSTALL_SH.read_text(encoding="utf-8")
    assert "litelayer-prog-*" in body
    assert "litelayer-kiosk" in body
    assert "daemon-reload" in body
