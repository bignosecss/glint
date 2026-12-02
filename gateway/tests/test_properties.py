"""Regression properties for bugs this repository has already fixed.

Each test encodes a bug's invariant rather than replaying one example, so a
reintroduced bug fails on some generated input even if the original repro no
longer applies. The Mac app's half of the same suite lives in
mac/Tests/PropertyTests/main.swift and runs via `make test-swift`.

Covered here:
  0013  openai TTS without an address refuses to start; none never does
  0014  make clean keeps the rollback state unless CLEAN_STATE=1
  0016  (Mac side) gateway sessions bypass the system proxy
  0017  a bare checkout reports version/git_sha "dev"
  4ee476a  /version reads the git identity the deploy writes
  e87a1d3  wait-ready and smoke probe GLINT_BIND, not assumed loopback
  4ee476a  wait-ready reports elapsed seconds, never the URL
  dfab1b9  state/current.env owns the running image; the assertion compares it
           and deploy/rollback actually call it
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest
from httpx import ASGITransport, AsyncClient
from hypothesis import HealthCheck, given, settings
from hypothesis import strategies as st

from app.config import Settings
from app.main import create_app

ROOT = Path(__file__).resolve().parents[2]
PROBE = ROOT / "scripts/probe-url.sh"
WAIT_READY = ROOT / "scripts/wait-ready.sh"
DEPLOY_LIB = ROOT / "scripts/deploy-lib.sh"

# Environment values cannot contain NUL or lone surrogates.
TEXT = st.text(
    alphabet=st.characters(blacklist_categories=("Cs",), blacklist_characters="\x00"),
    max_size=30,
)
HOSTS = st.sampled_from(
    ["", "0.0.0.0", "127.0.0.1", "192.168.1.20", "homelab.tailnet.ts.net", "::", "localhost"]
)
HEX = st.text(alphabet="0123456789abcdef", min_size=6, max_size=12)
WHITESPACE = st.text(alphabet=" \t\n\r", max_size=10)
URL = st.builds(
    lambda host, port: f"http://{host}:{port}/v1",
    st.sampled_from(["127.0.0.1", "tts", "192.168.1.20", "homelab.tailnet.ts.net"]),
    st.integers(min_value=1024, max_value=65535),
)

# These properties touch real files/procs, so no per-example deadline. The
# function-scoped fixtures (monkeypatch, tmp_path) are safe here because every
# example resets what it uses before asserting.
FAST = settings(
    max_examples=30,
    deadline=None,
    suppress_health_check=[HealthCheck.function_scoped_fixture],
)

BASE_SETTINGS = {
    "llm_provider": "stub",
    "tts_mode": "none",
    "llm_model": "stub-model",
    "auth_token": "",
    "max_input_chars": 100,
}


def make_settings(**overrides) -> Settings:
    return Settings(_env_file=None, **{**BASE_SETTINGS, **overrides})


def clean_env(extra: dict[str, str] | None = None) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if not k.startswith("GLINT_")}
    env.update(extra or {})
    return env


def run_bash(
    script: str, *args: str, env: dict[str, str] | None = None
) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", "-c", script, "bash", *args],
        env=env or os.environ.copy(),
        text=True,
        capture_output=True,
    )


# ── 0013: TTS has no invented address ──────────────────────────────────────


@FAST
@given(url=WHITESPACE)
def test_openai_tts_without_an_address_refuses_to_start(url: str) -> None:
    assert not url.strip()
    with pytest.raises(RuntimeError, match="GLINT_TTS_BASE_URL"):
        create_app(make_settings(tts_mode="openai", tts_base_url=url))


@FAST
@given(url=URL)
def test_openai_tts_with_an_address_starts(url: str) -> None:
    assert create_app(make_settings(tts_mode="openai", tts_base_url=url)) is not None


@FAST
@given(url=TEXT)
def test_disabled_tts_never_cares_about_the_address(url: str) -> None:
    app = create_app(make_settings(tts_mode="none", tts_base_url=url))
    assert app.state.glint.tts_enabled is False


def test_tts_has_no_default_address() -> None:
    settings = Settings(_env_file=None)
    assert settings.tts_mode == "none"
    assert settings.tts_base_url == ""


# ── 4ee476a: the build identity comes from the environment ─────────────────


@FAST
@given(version=TEXT, sha=TEXT)
def test_version_identity_is_read_from_the_environment(
    version: str, sha: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("GLINT_VERSION", version)
    monkeypatch.setenv("GLINT_GIT_SHA", sha)
    settings = Settings(_env_file=None)
    assert settings.version == version
    assert settings.git_sha == sha


def test_version_defaults_to_dev() -> None:
    # 0017: a checkout reports what it is, not a release it cannot know.
    settings = Settings(_env_file=None)
    assert settings.version == "dev"
    assert settings.git_sha == "dev"


async def test_version_endpoint_reports_the_environment_identity(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("GLINT_VERSION", "0.2.1-3-gabc1234")
    monkeypatch.setenv("GLINT_GIT_SHA", "abc1234")
    app = create_app(Settings(_env_file=None))
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as client:
        body = (await client.get("/version")).json()
    assert body["version"] == "0.2.1-3-gabc1234"
    assert body["git_sha"] == "abc1234"


# ── e87a1d3: probe the address the gateway actually binds ──────────────────


@FAST
@given(probe=HOSTS, bind=HOSTS, port=st.integers(min_value=1, max_value=65535))
def test_probe_url_follows_the_bind_address(probe: str, bind: str, port: int) -> None:
    result = run_bash(
        'source "$1"; glint_probe_url',
        str(PROBE),
        env=clean_env({"GLINT_PROBE_HOST": probe, "GLINT_BIND": bind, "GLINT_PORT": str(port)}),
    )
    assert result.returncode == 0, result.stderr

    host = probe or bind or "127.0.0.1"
    if host == "0.0.0.0":
        host = "127.0.0.1"
    assert result.stdout.strip() == f"http://{host}:{port}"


def test_probe_host_is_shared_by_wait_ready_and_smoke() -> None:
    for script in (WAIT_READY, ROOT / "scripts/smoke.sh"):
        text = script.read_text()
        assert "scripts/probe-url.sh" in text
        assert "glint_probe_url" in text


# ── 4ee476a + e87a1d3: wait-ready's probe and its message ──────────────────


def _mock_tools(directory: Path) -> None:
    """A curl and sleep that never touch the network or the clock."""
    directory.mkdir(parents=True, exist_ok=True)
    curl = directory / "curl"
    curl.write_text(
        '#!/usr/bin/env bash\nprintf \'%s\\n\' "$@" >> "$CURL_LOG"\nexit "${CURL_EXIT:-0}"\n'
    )
    sleep = directory / "sleep"
    sleep.write_text("#!/usr/bin/env bash\nexit 0\n")
    curl.chmod(0o755)
    sleep.chmod(0o755)


@FAST
@given(bind=HOSTS, port=st.integers(min_value=1, max_value=65535), ready=st.booleans())
def test_wait_ready_probes_bind_and_reports_seconds(
    tmp_path: Path, bind: str, port: int, ready: bool
) -> None:
    case = tmp_path / "wait-ready"
    shutil.rmtree(case, ignore_errors=True)
    scripts = case / "scripts"
    scripts.mkdir(parents=True)
    for name in ("wait-ready.sh", "probe-url.sh"):
        shutil.copy2(ROOT / "scripts" / name, scripts / name)
    binary = case / "bin"
    _mock_tools(binary)
    log = case / "curl.log"

    host = bind or "127.0.0.1"
    if host == "0.0.0.0":
        host = "127.0.0.1"
    expected_url = f"http://{host}:{port}/readyz"

    result = subprocess.run(
        ["bash", str(scripts / "wait-ready.sh"), "1"],
        env=clean_env(
            {
                "PATH": f"{binary}:{os.environ.get('PATH', '')}",
                "GLINT_BIND": bind,
                "GLINT_PORT": str(port),
                "CURL_LOG": str(log),
                "CURL_EXIT": "0" if ready else "7",
            }
        ),
        text=True,
        capture_output=True,
    )

    urls = {
        arg
        for line in log.read_text().splitlines()
        for arg in line.split()
        if arg.startswith("http")
    }
    assert urls == {expected_url}

    if ready:
        assert result.returncode == 0
        # The old loop printed $_ — the URL — instead of the elapsed seconds.
        assert result.stdout == "gateway ready after 1s\n"
        assert "http" not in result.stdout
    else:
        assert result.returncode == 1
        assert "gateway not ready after 1s; last response:" in result.stderr
        assert "http" not in result.stdout


# ── dfab1b9: the state file owns the image, and the assertion proves it ────


@FAST
@given(image=TEXT, rev=TEXT, version=TEXT)
def test_clear_state_env_removes_every_image_override(image: str, rev: str, version: str) -> None:
    result = run_bash(
        'source "$1"; clear_state_env; '
        "for v in GLINT_GATEWAY_IMAGE GLINT_REV GLINT_VERSION; do "
        'printf "%s=%s\\n" "$v" "${!v-UNSET}"; done',
        str(DEPLOY_LIB),
        env=clean_env(
            {
                "GLINT_GATEWAY_IMAGE": image,
                "GLINT_REV": rev,
                "GLINT_VERSION": version,
            }
        ),
    )
    assert result.returncode == 0, result.stderr
    assert result.stdout.splitlines() == [
        "GLINT_GATEWAY_IMAGE=UNSET",
        "GLINT_REV=UNSET",
        "GLINT_VERSION=UNSET",
    ]


@FAST
@given(running=HEX, built=HEX, expected=HEX)
def test_image_assertion_compares_running_to_expected(
    tmp_path: Path, running: str, built: str, expected: str
) -> None:
    case = tmp_path / "deploy"
    shutil.rmtree(case, ignore_errors=True)
    binary = case / "bin"
    binary.mkdir(parents=True)
    docker = binary / "docker"
    docker.write_text(
        "#!/usr/bin/env bash\n"
        'case "$1" in\n'
        "  compose) printf '%s\\n' \"$MOCK_CONTAINER\" ;;\n"
        "  inspect) printf '%s\\n' \"$MOCK_RUNNING\" ;;\n"
        "  image) printf '%s\\n' \"$MOCK_BUILT\" ;;\n"
        "esac\n"
    )
    docker.chmod(0o755)

    result = subprocess.run(
        [
            "bash",
            "-c",
            'source "$1"; assert_deployed_image "$2"',
            "bash",
            str(DEPLOY_LIB),
            expected,
        ],
        env=clean_env(
            {
                "PATH": f"{binary}:{os.environ.get('PATH', '')}",
                "MOCK_CONTAINER": "container",
                "MOCK_RUNNING": f"sha256:{running}",
                "MOCK_BUILT": f"sha256:{built}",
            }
        ),
        text=True,
        capture_output=True,
    )

    assert (result.returncode == 0) == (running == built)
    if running == built:
        assert f"assert: gateway runs {expected} (sha256:{built})" in result.stdout
    else:
        assert "assert: gateway ran" not in result.stdout
        assert f"expected {expected} (sha256:{built})" in result.stderr


def test_deploy_and_rollback_call_the_image_assertion() -> None:
    for name in ("deploy.sh", "rollback.sh"):
        lines = (ROOT / "scripts" / name).read_text().splitlines()
        assertion = [
            i
            for i, line in enumerate(lines)
            if "assert_deployed_image" in line and not line.lstrip().startswith("#")
        ]
        started = [
            i
            for i, line in enumerate(lines)
            if "up -d" in line and not line.lstrip().startswith("echo")
        ]
        assert assertion, name
        assert started, name
        # The real compose call, not the dry-run echo, must come first.
        assert max(started) < max(assertion), name


def test_deploy_state_is_the_only_image_owner() -> None:
    deploy = (ROOT / "scripts/deploy.sh").read_text()
    # The state file is the single owner: clear what a sourced .env exported
    # before compose gets to choose between the environment and the file.
    assert deploy.index("source .env") < deploy.index("clear_state_env")
    for key in ("GLINT_GATEWAY_IMAGE", "GLINT_REV", "GLINT_VERSION"):
        assert re.search(rf"^{key}=", deploy, re.M)

    compose = (ROOT / "compose.yaml").read_text()
    assert "GLINT_GATEWAY_IMAGE: ${GLINT_REV:-dev}" not in compose
    assert "GLINT_GIT_SHA: ${GLINT_REV:-dev}" in compose
    assert "GLINT_VERSION: ${GLINT_VERSION:-dev}" in compose
    assert "${GLINT_GATEWAY_IMAGE:-glint/gateway:dev}" in compose


# ── 0014: make clean keeps the rollback state ──────────────────────────────


@FAST
@given(clean_state=st.sampled_from([None, "", "0", "1", "true", "01", " 1", "2"]))
def test_make_clean_keeps_rollback_state_unless_explicit(
    tmp_path: Path, clean_state: str | None
) -> None:
    case = tmp_path / "clean"
    shutil.rmtree(case, ignore_errors=True)
    (case / "state").mkdir(parents=True)
    for name in ("current.env", "previous.env"):
        (case / "state" / name).write_text("GLINT_GATEWAY_IMAGE=glint/gateway:test\n")
    for directory in (
        "build",
        "gateway/.venv",
        "gateway/.pytest_cache",
        "gateway/.ruff_cache",
        "mac/.build",
    ):
        target = case / directory
        target.mkdir(parents=True)
        (target / "artifact").write_text("x")
    shutil.copy2(ROOT / "Makefile", case / "Makefile")

    env = clean_env()
    env.pop("CLEAN_STATE", None)
    if clean_state is not None:
        env["CLEAN_STATE"] = clean_state

    result = subprocess.run(
        ["make", "-s", "-f", "Makefile", "clean"],
        cwd=case,
        env=env,
        text=True,
        capture_output=True,
    )
    assert result.returncode == 0, result.stderr

    keeps_state = clean_state != "1"
    for name in ("current.env", "previous.env"):
        assert (case / "state" / name).exists() == keeps_state
    assert not (case / "build").exists()
    assert not (case / "gateway/.venv").exists()
