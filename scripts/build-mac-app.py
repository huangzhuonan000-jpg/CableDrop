"""Package the native SwiftPM executable as a local menu bar application."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

from settings import ROOT, Problem, configuration, development_identities, tr


def build(adhoc=False):
    team, prefix = configuration(require_team=not adhoc)
    identity = "-" if adhoc else next((key for key, value in development_identities().items() if value == team), None)
    if not identity:
        raise Problem(tr("Run setup.command to choose a valid development certificate.", "请运行 setup.command 选择可用的开发证书。"))
    subprocess.run([ROOT / "scripts/build-cli.sh"], check=True)
    build_dir = Path(os.environ.get("CABLEDROP_BUILD_DIR", ROOT / "mac/.build"))
    dist = Path(os.environ.get("CABLEDROP_DIST_DIR", ROOT / "dist"))
    dist.mkdir(parents=True, exist_ok=True)
    dest = dist / "CableDrop.app"
    with tempfile.TemporaryDirectory(prefix=".cabledrop-", dir=dist) as temp:
        work = Path(temp)
        app = work / "CableDrop.app"
        contents = app / "Contents"
        resources = contents / "Resources"
        resources.mkdir(parents=True)
        (contents / "MacOS").mkdir()
        shutil.copy2(build_dir / "release/cabledrop", contents / "MacOS/CableDrop")
        template = (ROOT / "mac/Bundle/Info.plist").read_text()
        info = plistlib.loads(template.replace("$(CABLEDROP_BUNDLE_PREFIX)", prefix).encode())
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        for lang in ("en", "zh-Hans", "zh-Hant"):
            loc = lang + ".lproj"
            shutil.copytree(ROOT / "mac/Bundle" / loc, resources / loc)
            table = ROOT / "mac/Sources/CableDropCore" / loc / "Localizable.strings"
            if table.is_file():
                shutil.copy2(table, resources / loc)
        iconset = work / "CableDrop.iconset"
        iconset.mkdir()
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                dim = str(size * scale)
                filename = f"icon_{size}x{size}" + ("@2x" if scale == 2 else "") + ".png"
                subprocess.run(["sips", "-z", dim, dim, ROOT / "mac/Bundle/CableDrop.png",
                                "--out", iconset / filename], check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", resources / "CableDrop.icns"], check=True)
        subprocess.run(["codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", identity, app], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        if dest.exists():
            old = plistlib.loads((dest / "Contents/Info.plist").read_bytes())
            if old.get("CFBundleExecutable") != "CableDrop" or "CableDropPhoneBundleID" not in old:
                raise Problem(tr("Move the existing app out of dist and try again.", "请先移走 dist 里现有的 App，再重试。"))
            dest.rename(work / "previous.app")
        try:
            app.rename(dest)
        except OSError:
            if (work / "previous.app").exists():
                (work / "previous.app").rename(dest)
            raise
    print(tr("Built dist/CableDrop.app. Open it to show the menu bar icon.", "构建完成。打开 dist/CableDrop.app 即可看到菜单栏图标。"))


if __name__ == "__main__":
    try:
        if sys.argv[1:] not in ([], ["--adhoc"]):
            raise Problem(tr("Usage: build-mac.command [--adhoc]", "用法：build-mac.command [--adhoc]"))
        build(adhoc=sys.argv[1:] == ["--adhoc"])
    except (Problem, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc) if isinstance(exc, Problem) else tr("Mac build failed. See the build output above.", "Mac 构建失败，请查看上面的构建输出。"))
