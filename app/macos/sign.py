"""Sign local builds with the same per-user certificate across updates."""
import fcntl
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def make_identity(directory, keychain, password):
    config = """[req]
distinguished_name=subject
x509_extensions=signing
[subject]
[signing]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
"""
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        work = Path(temp)
        (work / "sign.cnf").write_text(config)
        run("openssl", "req", "-new", "-x509", "-newkey", "rsa:3072", "-sha256",
            "-nodes", "-days", "3650", "-config", "sign.cnf", "-subj",
            "/CN=KillDialog Local Build/", "-keyout", "key.pem", "-out", "cert.pem",
            cwd=work, stderr=subprocess.DEVNULL)
        # System openssl produces a PKCS#12 that the system Keychain can import.
        run("/usr/bin/openssl", "pkcs12", "-export", "-inkey", "key.pem", "-in",
            "cert.pem", "-out", "sign.p12", "-passout", "stdin", cwd=work,
            input=(password + "\n").encode())
        fingerprint = subprocess.check_output(["openssl", "x509", "-noout",
            "-fingerprint", "-sha1", "-in", work / "cert.pem"], text=True)
        run("security", "create-keychain", "-p", password, keychain)
        run("security", "unlock-keychain", "-p", password, keychain)
        run("security", "import", work / "sign.p12", "-P", password, "-T",
            "/usr/bin/codesign", "-k", keychain)
        (directory / "certificate.sha1").write_text(fingerprint.split("=")[1].strip().replace(":", ""))


def sign():
    options = sys.argv[1:]
    if "KD_MAC_SIGN_IDENTITY" in os.environ:
        run("codesign", "--force", "--sign", os.environ["KD_MAC_SIGN_IDENTITY"], *options)
        return
    original_mask = os.umask(0o077)
    directory = Path.home() / "Library/Application Support/KillDialog-Signing"
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    if directory.is_symlink() or directory.stat().st_uid != os.getuid() or directory.stat().st_mode & 0o077:
        raise RuntimeError(f"Signing directory must be private to the building user: {directory}")
    with (directory / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        keychain = directory / "build.keychain-db"
        unlock = directory / "unlock"
        if not unlock.exists():
            if keychain.exists():
                raise RuntimeError("Restore the existing local signing credentials before rebuilding")
            unlock.write_text(secrets.token_urlsafe(48))
        password = unlock.read_text()
        if not keychain.exists():
            if (directory / "certificate.sha1").exists():
                raise RuntimeError("Restore the existing local signing keychain before rebuilding")
            make_identity(directory, keychain, password)
        fingerprint = (directory / "certificate.sha1").read_text().strip()
        run("security", "unlock-keychain", "-p", password, keychain)
        try:
            os.umask(original_mask)
            run("codesign", "--force", "--keychain", keychain, "--sign", fingerprint,
                "--timestamp=none", *options)
        finally:
            run("security", "lock-keychain", keychain)


if __name__ == "__main__":
    sign()
