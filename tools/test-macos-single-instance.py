#!/usr/bin/env python3
"""Run from the repo root. The default is an isolated fixture; --installed tests an already running 0.2.5+."""
import argparse
import concurrent.futures
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import tempfile
import time
import uuid


def run(args, **kwargs):
    return subprocess.run(list(map(str, args)), text=True, capture_output=True, **kwargs)


def pids(binary):
    rows = run(["ps", "-axo", "pid=,comm="], check=True).stdout.splitlines()
    return {int(row.strip().split(None, 1)[0]) for row in rows
            if len(row.strip().split(None, 1)) == 2 and row.strip().split(None, 1)[1] == str(binary)}


def wait(test, message, seconds=18):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = test()
        if value:
            return value
        time.sleep(0.12)
    raise AssertionError(message)


def startups(path):
    if not path.exists():
        return []
    return [int(x) for x in re.findall(r"event=startup[^\n]*?\bpid=(\d+)", path.read_text())]


def direct(binary, args=(), env=None):
    return subprocess.Popen([str(binary), *args], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def launch(app, args=(), new=True, env=None):
    cmd = ["open", "-g", "-j"] + (["-n"] if new else []) + ["-a", str(app)]
    for k, v in (env or {}).items():
        cmd += ["--env", f"{k}={v}"]
    if args:
        cmd += ["--args", *args]
    result = run(cmd, timeout=15)
    if result.returncode and not (new and ("-10805" in result.stderr or "MultipleInstancesProhibited" in result.stderr
                                           or "already running" in result.stderr.lower() or "already in use" in result.stderr.lower())):
        raise RuntimeError(result.stderr.strip())
    return result.returncode


def verify_existing(app, log, lock, env=None):
    binary = app / "Contents/MacOS/KillDialog"
    initial = pids(binary)
    assert len(initial) == 1, f"Expected one resident, found {initial}"
    owner = initial.pop()
    before = startups(log)
    assert before.count(owner) == 1, f"Missing or duplicate startup for {owner}"
    holder = run(["/usr/sbin/lsof", "-a", "-p", owner, lock], timeout=10)
    assert holder.returncode == 0, "Resident must hold the lock before exercising duplicate entry points"
    combined = {**os.environ, **(env or {})}
    if env:
        combined["KD_FIXTURE_DENIED"] = "1"
    flags = [(), ("--ask-permission",), ("--probe-test",), ("--capture-test",), ("--close-test", "invalid.killdialog.test")]
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(flags)) as pool:
        futures = [pool.submit(launch, app, params, True, env) for params in flags]
        codes = [f.result() for f in futures]
    launch(app, new=False, env=env)
    children = [direct(binary, params, combined) for params in flags]
    try:
        for child in children:
            assert child.wait(timeout=12) == 0
    finally:
        for child in children:
            if child.poll() is None:
                child.terminate()
    wait(lambda: pids(binary) == {owner}, "Extra or replaced resident")
    time.sleep(1.5)
    assert pids(binary) == {owner} and startups(log) == before
    print(f"PASS incumbent pid={owner}; open -n return codes={codes}; normal reopen + {len(children)} direct entries; new startup records=0", flush=True)


def fixture(root):
    work = root.resolve()
    app = work / "InstanceFixture.app"
    main = app / "Contents/MacOS"
    data = work / "user/Library/Application Support/KillDialog"
    sources = work / "src"
    sources.mkdir(); main.mkdir(parents=True); data.mkdir(parents=True)
    resources = app / "Contents/Resources"
    shutil.copytree("app/macos/Resources", resources)
    shutil.copy2("app/shared/policy.json", resources / "policy.json")
    token = "dev.killdialog.fixture." + uuid.uuid4().hex
    info = plistlib.loads(Path("app/macos/Info.plist").read_bytes())
    assert info.get("LSMultipleInstancesProhibited") is True
    info.update(CFBundleIdentifier=token, CFBundleName="InstanceFixture", CFBundleDisplayName="InstanceFixture")
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    lock, markers = work / "instance.lock", work / "signals"
    env = {"CFFIXED_USER_HOME": str(work / "user"), "KD_FIXTURE_MARKERS": str(markers)}
    # Compile the production AppDelegate and flock implementation. Replace external
    # AX access and its prompt with observable fixture hooks. No real windows are scanned.
    for src in Path("app/macos/Sources").glob("*.swift"):
        s = src.read_text()
        if src.name == "AppDelegate.swift":
            old = "/private/tmp/dev.killdialog.app.instance.lock"
            assert old in s
            s = s.replace(old, str(lock)).replace('dev.killdialog.app.show-existing', token + '.show-existing')
        if src.name == "AX.swift":
            a = s.index("        permissionLock.lock()", s.index("static func permissionStatus("))
            b = s.index("\n    }", a)
            s = s[:a] + '        return (ProcessInfo.processInfo.environment["KD_FIXTURE_DENIED"] != "1", false, nil)' + s[b:]
            a = s.index("    static func requestTrust() {")
            b = s.index("\n    }", a)
            s = s[:a] + '    static func requestTrust() { FixtureSignal.mark("prompt")' + s[b:]
        if src.name == "Watcher.swift":
            hook = "source.setEventHandler { [weak self] in self?.scan() }"
            assert hook in s
            s = s.replace(hook, 'FixtureSignal.mark("watcher")\n        source.setEventHandler {}')
        (sources / src.name).write_text(s)
    (sources / "FixtureSignal.swift").write_text(r'''import Foundation
import Darwin
enum FixtureSignal {
    static func mark(_ event: String) {
        let fd = Darwin.open(ProcessInfo.processInfo.environment["KD_FIXTURE_MARKERS"]!, O_CREAT | O_APPEND | O_WRONLY, 0o600)
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try! file.write(contentsOf: Data("\(event) \(getpid())\n".utf8))
        try! file.close()
    }
}
''')
    binary = main / "KillDialog"
    build = run(["swiftc", "-whole-module-optimization", "-swift-version", "5", *sorted(sources.glob("*.swift")), "-o", binary])
    if build.returncode:
        raise RuntimeError(build.stderr)
    run(["codesign", "--force", "--sign", "-", app], check=True)
    perm = data / "perm.log"
    children = []
    try:
        children = [direct(binary, env={**os.environ, **env}) for _ in range(6)]
        first = wait(lambda: startups(perm), "No owner elected after cold contention")[0]
        wait(lambda: pids(binary) == {first}, "Cold starters did not converge")
        assert startups(perm) == [first]
        inode = lock.stat().st_ino
        verify_existing(app, perm, lock, env)
        assert markers.read_text().splitlines() == [f"watcher {first}"], "Unexpected extra watcher or authorization request"
        os.kill(first, signal.SIGTERM)
        wait(lambda: not pids(binary), "The fixture owner did not exit")
        assert lock.exists(), "Keep the lock inode between launches"
        launch(app, env=env)
        fresh = wait(lambda: next((p for p in startups(perm) if p != first), None), "A new owner could not acquire the released lock")
        assert lock.stat().st_ino == inode, "Owner replacement recreated the lock file"
        assert pids(binary) == {fresh} and startups(perm) == [first, fresh]
        wait(lambda: markers.read_text().splitlines() == [f"watcher {first}", f"watcher {fresh}"], "Replacement did not start exactly one watcher")
        print(f"PASS six cold direct launches elected {first}; after its exit new owner {fresh} acquired the same lock; permission prompts=0", flush=True)
    finally:
        for pid in pids(binary):
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        for child in children:
            child.wait(timeout=12)
        wait(lambda: not pids(binary), "Test fixture did not exit")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--installed", action="store_true", help="Exercise the resident installation without terminating it")
    args = parser.parse_args()
    if args.installed:
        app = Path("/Applications/KillDialog.app")
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        assert info.get("LSMultipleInstancesProhibited") is True, "Install a build with all-entry-point singleton handling"
        verify_existing(app, Path.home() / "Library/Application Support/KillDialog/perm.log",
                        Path("/private/tmp/dev.killdialog.app.instance.lock"))
    else:
        with tempfile.TemporaryDirectory(prefix="kd-single-") as staging:
            fixture(Path(staging))
