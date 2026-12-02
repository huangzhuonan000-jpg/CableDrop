"""Build for a Personal Team or development team and install on the selected USB iPhone."""
import datetime as dt
import fnmatch
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

from settings import ROOT, Problem, atomic_write, choose, configuration, tr

LOCAL = ROOT / ".local"


class WaitForPhone(Problem):
    pass


def run(args, timeout=120):
    return subprocess.run(args, capture_output=True, cwd=ROOT, timeout=timeout)


def explain(raw):
    text = raw.decode(errors="replace").lower()
    if "maximum number" in text or "three apps" in text:
        return tr("Your development account has reached an app or App ID limit. Check the account in Xcode.",
                  "开发账户的 App 或编号名额已用完，请在 Xcode 中检查。")
    if "developer mode" in text:
        return tr("Enable Developer Mode in iPhone Settings > Privacy & Security.", "请在 iPhone 设置 › 隐私与安全性中开启开发者模式。")
    if "locked" in text or "passcode" in text:
        return tr("Unlock the iPhone and keep it connected.", "请解锁 iPhone 并保持接线。")
    if "identifier" in text and ("register" in text or "available" in text):
        return tr("Choose a unique bundle prefix in Config/Local.xcconfig and rebuild both apps.",
                  "请在 Config/Local.xcconfig 选择唯一的编号前缀并重新构建两端。")
    return tr("Check the cable, device trust, network and Xcode account. Open ios/CableDrop.xcodeproj in Xcode to see Apple's diagnostic.",
              "请检查数据线、设备信任、网络和 Xcode 账户。用 Xcode 打开 ios/CableDrop.xcodeproj 可查看 Apple 的详细提示。")


def device_json(args):
    result = run(["/usr/bin/xcrun", "devicectl", *args, "--timeout", "15", "--json-output", "-"], timeout=25)
    if result.returncode:
        raise Problem(explain(result.stderr + result.stdout))
    return json.loads(result.stdout)["result"]


def device_key(value):
    return value.replace("-", "").upper()


def wired_phones(rows):
    phones = {}
    for row in rows:
        hardware = row.get("hardwareProperties", {})
        connection = row.get("connectionProperties", {})
        identifier = hardware.get("udid")
        kind = hardware.get("deviceType", "") or hardware.get("productType", "")
        if identifier and kind.lower().startswith("iphone") and connection.get("transportType") == "wired":
            phones[identifier] = row.get("deviceProperties", {}).get("name") or "iPhone"
    return phones


def select_phone(phones, remembered=None, requested=None):
    if requested:
        for device in phones:
            if device_key(device) == device_key(requested):
                return device
        raise WaitForPhone(tr("Reconnect the selected iPhone by USB.", "请用数据线重新连接所选 iPhone。"))
    if not phones:
        raise WaitForPhone(tr("Connect and unlock an iPhone, trust this computer, then run the installer again.",
                         "请插线、解锁 iPhone 并信任此电脑，然后再运行安装脚本。"))
    devices = sorted(phones, key=lambda d: (phones[d], d))
    return choose(devices, [f"{phones[d]} (…{d[-6:]})" for d in devices], remembered,
                  tr("Choose the iPhone to install on", "选择要安装到的 iPhone"))


def connected():
    return wired_phones(device_json(["list", "devices"]).get("devices", []))


def verify_ready(device):
    state = device_json(["device", "info", "lockState", "--device", device])
    lock = state.get("deviceLockState", state.get("lockState", state))
    if isinstance(lock, dict):
        lock = next((lock[key] for key in ("isLocked", "locked", "isPasscodeRequired", "passcodeRequired") if key in lock), None)
    if lock is True or lock == "locked":
        raise WaitForPhone(tr("Unlock this iPhone and keep its screen on.", "请解锁这部 iPhone，并保持屏幕亮起。"))
    if lock is not False and lock != "unlocked":
        raise Problem(tr("Xcode could not confirm the lock state. Reconnect the iPhone.", "Xcode 未能确认锁屏状态，请重新连接 iPhone。"))


def ready_phone(remembered=None, requested=None, wait=False):
    previous = ""
    while True:
        try:
            requested = select_phone(connected(), remembered, requested)
            verify_ready(requested)
            return requested
        except WaitForPhone as error:
            if not wait:
                raise
            if str(error) != previous:
                print(error, file=sys.stderr, flush=True)
                previous = str(error)
            time.sleep(2)


def build_signed(work, device):
    destination = f"platform=iOS,id={device}" if device else "generic/platform=iOS"
    args = ["/usr/bin/xcodebuild", "-quiet", "-project", "ios/CableDrop.xcodeproj", "-scheme", "CableDrop",
            "-configuration", "Release", "-destination", destination, "-derivedDataPath", work / "build",
            "-allowProvisioningUpdates", f"CONFIGURATION_BUILD_DIR={work / 'products'}", "COMPILER_INDEX_STORE_ENABLE=NO"]
    if device:
        args.append("-allowProvisioningDeviceRegistration")
    print(tr("Building with your Xcode account…", "正在用你的 Xcode 账户构建……"), flush=True, file=sys.stderr)
    result = run(args + ["build"], timeout=900)
    if result.returncode:
        raise Problem(explain(result.stderr + result.stdout))
    return work / "products/CableDrop.app"


def check_profile(app, team, bundle, device):
    signed = run(["/usr/bin/codesign", "--verify", "--strict", app])
    decoded = run(["/usr/bin/security", "cms", "-D", "-i", app / "embedded.mobileprovision"])
    info = run(["/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", app])
    if any(result.returncode for result in (signed, decoded, info)):
        raise Problem(tr("Signature verification failed.", "签名验证失败。"))
    profile = plistlib.loads(decoded.stdout)
    entitlements = plistlib.loads(info.stdout)
    identifier = entitlements.get("application-identifier", "")
    valid = (plistlib.loads((app / "Info.plist").read_bytes()).get("CFBundleIdentifier") == bundle
             and team in profile["TeamIdentifier"] and entitlements.get("com.apple.developer.team-identifier") == team
             and identifier.endswith("." + bundle) and fnmatch.fnmatchcase(identifier, profile["Entitlements"]["application-identifier"]))
    if not valid:
        raise Problem(tr("The signature, profile and local bundle ID must match.", "签名、描述文件和本地 App 编号必须一致。"))
    if device and device_key(device) not in {device_key(d) for d in profile.get("ProvisionedDevices", [])}:
        raise Problem(tr("Register this iPhone in Xcode first.", "请先在 Xcode 里登记这部 iPhone。"))
    expiry = profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc)
    if expiry <= dt.datetime.now(dt.timezone.utc):
        raise Problem(tr("The profile has expired. Refresh it in Xcode.", "描述文件已到期，请在 Xcode 中刷新。"))
    return expiry


def main(args):
    build_only = args == ["--build-only"]
    wait = args == ["--wait"]
    renew = len(args) == 3 and args[0] == "--renew"
    if args and not build_only and not renew and not wait:
        raise Problem(tr("Usage: install-iphone.command [--wait | --build-only]", "用法：install-iphone.command [--wait | --build-only]"))
    team, prefix = configuration()
    bundle = prefix + ".ios"
    device = None
    if renew and bundle != args[2]:
        raise Problem(tr("Select the source folder used to build this Mac app.", "请选择构建这款 Mac 端时使用的源码文件夹。"))
    if not build_only:
        remembered = LOCAL / "device"
        device = ready_phone(remembered.read_text().strip() if remembered.exists() else None,
                             args[1] if renew else os.environ.get("CABLEDROP_DEVICE"), wait)
    with tempfile.TemporaryDirectory(prefix="cabledrop-sign-") as temp:
        app = build_signed(Path(temp), device)
        expiry = check_profile(app, team, bundle, device)
        if build_only:
            print(tr("Signature and profile verified.", "签名和描述文件已验证。"))
            return
        ready_phone(requested=device, wait=wait)
        result = run(["/usr/bin/xcrun", "devicectl", "device", "install", "app", "--device", device,
                      "--timeout", "90", "--json-output", "-", app])
        if result.returncode:
            raise Problem(explain(result.stderr + result.stdout))
    LOCAL.mkdir(mode=0o700, exist_ok=True)
    atomic_write(LOCAL / "device", device + "\n")
    record = {"device": device, "expiry": expiry.isoformat()}
    atomic_write(LOCAL / "last-install.json", json.dumps(record) + "\n")
    if renew:
        print(json.dumps(record))
    else:
        print(tr("Installed. Open CableDrop on your iPhone. Profile expires ", "安装完成。请在 iPhone 上打开「直传」。描述文件到期时间为 ") +
              expiry.astimezone().strftime("%Y-%m-%d %H:%M %Z"))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (Problem, subprocess.TimeoutExpired, OSError, ValueError, KeyError) as exc:
        sys.exit(str(exc) if isinstance(exc, Problem) else tr("Check Xcode and the USB connection, then try again.", "请检查 Xcode 和数据线后重试。"))
