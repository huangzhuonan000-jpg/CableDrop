"""Shared local signing settings and bilingual command-line prompts."""
import hashlib
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "Config/Local.xcconfig"
DEFAULTS = ROOT / "Config/Defaults.xcconfig"


class Problem(Exception):
    pass


def system_language():
    result = subprocess.run(["/usr/bin/defaults", "read", "-g", "AppleLanguages"],
                            capture_output=True, text=True)
    match = re.search(r'^\s*"?([A-Za-z][\w-]*)', result.stdout, re.M)
    return (match.group(1) if match else os.environ.get("LANG", "en")).lower()


LANGUAGE = system_language()


def tr(english, chinese):
    return chinese if LANGUAGE.startswith("zh") else english


def atomic_write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp.write(value.encode("utf-8"))
    os.replace(temp.name, path)


def assignments(path):
    if not path.exists():
        return {}
    pairs = {}
    for line in path.read_text().splitlines():
        match = re.fullmatch(r"\s*(\w+)\s*=\s*(.*?)\s*", line.split("//", 1)[0])
        if match:
            pairs[match[1]] = match[2]
    return pairs


def team_prefix(team):
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise Problem(tr("Invalid development team ID.", "开发团队编号无效。"))
    return "io.github.cabledrop." + team.lower()


def configuration(require_team=True):
    settings = {**assignments(DEFAULTS), **assignments(CONFIG)}
    prefix = settings.get("CABLEDROP_BUNDLE_PREFIX", "")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", prefix):
        raise Problem(tr("Check CABLEDROP_BUNDLE_PREFIX in Config/Local.xcconfig.",
                         "请检查 Config/Local.xcconfig 中的编号前缀。"))
    team = settings.get("DEVELOPMENT_TEAM", "")
    if require_team and not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise Problem(tr("Run setup.command first.", "请先运行 setup.command。"))
    return team, prefix


def development_identities():
    def output(args, data=None):
        return subprocess.run(args, input=data, capture_output=True).stdout

    identities = output(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"])
    usable = {key.upper().decode() for key in re.findall(
        rb'^\s*\d+\)\s+([0-9a-fA-F]{40})\s+"Apple Development:', identities, re.M)}
    certificates = output(["/usr/bin/security", "find-certificate", "-a", "-p", "-c", "Apple Development"])
    found = {}
    for pem in re.findall(rb"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", certificates, re.S):
        fingerprint = hashlib.sha1(ssl.PEM_cert_to_DER_cert(pem.decode("ascii"))).hexdigest().upper()
        if fingerprint in usable:
            subject = output(["/usr/bin/openssl", "x509", "-noout", "-subject", "-nameopt", "sep_multiline"], pem)
            match = re.search(rb"^\s*OU\s*=\s*([A-Z0-9]{10})\s*$", subject, re.M)
            if match:
                found[fingerprint] = match[1].decode()
    return found


def choose(values, labels, preferred, title):
    if len(values) == 1:
        return values[0]
    print(title)
    for index, (value, label) in enumerate(zip(values, labels), 1):
        print(f"  {index}. {label}" + (" *" if value == preferred else ""))
    while True:
        try:
            answer = input(tr("Enter a number (* = previous choice): ", "请输入序号（* 为上次选择）：")).strip()
        except EOFError:
            raise Problem(tr("Run this command in a terminal to choose.", "请在终端运行此命令并选择。")) from None
        if not answer and preferred in values:
            return preferred
        if answer.isascii() and answer.isdigit() and 1 <= int(answer) <= len(values):
            return values[int(answer) - 1]


def setup():
    teams = sorted(set(development_identities().values()))
    if not teams:
        raise Problem(tr("In Xcode Settings > Accounts, sign in, select your team and create an Apple Development certificate under Manage Certificates. Then run setup again.",
                         "请打开 Xcode 设置 › 账户，登录 Apple ID，选中团队，在「管理证书」中创建 Apple Development 证书，再运行 setup。"))
    previous = assignments(CONFIG)
    team = choose(teams, teams, previous.get("DEVELOPMENT_TEAM"),
                  tr("Choose a development team", "选择开发团队"))
    prefix = (previous.get("CABLEDROP_BUNDLE_PREFIX") if team == previous.get("DEVELOPMENT_TEAM") else None) or team_prefix(team)
    atomic_write(CONFIG, f"DEVELOPMENT_TEAM = {team}\nCABLEDROP_BUNDLE_PREFIX = {prefix}\n")
    configuration()
    print(tr("Setup complete. Connect and unlock your iPhone, then run install-iphone.command.",
             "配置完成。请接线并解锁 iPhone，然后运行 install-iphone.command。"))


def main():
    try:
        setup()
    except Problem as error:
        sys.exit(str(error))
    except OSError as error:
        message = tr("Setup could not access a file or tool. Check that the source folder is writable and the Xcode command line tools are installed.",
                     "配置时无法访问文件或工具。请确认源码文件夹可写，并已安装 Xcode 命令行工具。")
        if error.errno is not None:
            message += f" ({error.errno})"
        for path in (error.filename, error.filename2):
            if path is not None:
                message += f"\n{path}"
        sys.exit(message)


if __name__ == "__main__":
    main()
