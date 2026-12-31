"""Inspect local Android outputs without printing application contents or certificates."""
import os
import subprocess
import sys
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZipFile

tools = Path(os.environ["ANDROID_HOME"])
analyzer = tools / "cmdline-tools/latest/bin/apkanalyzer"
signer = max(
    (p for p in tools.glob("build-tools/*/apksigner") if p.parent.name.replace(".", "").isdigit()),
    key=lambda p: tuple(map(int, p.parent.name.split("."))),
)
outputs = Path("build/app/outputs")
android = "{http://schemas.android.com/apk/res/android}"
package = "agency.sairo.sairo_mobile"
trial = b"https://trial.sairo.agency"
production = b"https://app.sairo.agency"


def check(condition, label):
    if not condition:
        raise SystemExit(f"Unexpected Android output ({label})")


def read_archive(path):
    check(path.is_file() and path.stat().st_size > 0, "missing or empty package")
    archive = ZipFile(path)
    check(archive.testzip() is None, "archive integrity")
    return archive


def verify_apk(flavor, debug=False):
    mode = "debug" if debug else "release"
    apks = list((outputs / "apk" / flavor / mode).glob("*.apk"))
    check(len(apks) == 1, flavor + " " + mode + " APK count")
    apk = apks[0]
    verification = subprocess.run([signer, "verify", apk], capture_output=True)
    if debug:
        check(verification.returncode == 0, "ephemeral debug signing")
    else:
        check(verification.returncode == 1 and b"DOES NOT VERIFY" in verification.stderr,
              "unsigned APK")
    manifest = subprocess.run([analyzer, "manifest", "print", apk], capture_output=True, check=True)
    root = ElementTree.fromstring(manifest.stdout)
    suffix = ".internal" if flavor == "internal" else ""
    check(root.get("package") == package + suffix + (".debug" if debug else ""), "application ID")
    version = next(line.split()[1] for line in Path("pubspec.yaml").read_text().splitlines()
                   if line.startswith("version: "))
    name, code = version.split("+")
    expected_name = name + ("-internal" if suffix else "") + ("-test" if debug else "")
    check(root.get(android + "versionName") == expected_name and
          root.get(android + "versionCode") == code, "version")
    app = root.find("application")
    check(app is not None, "manifest")
    check(app.get(android + "debuggable", "false") == str(debug).lower(), "debuggable")
    for key in ("allowBackup", "usesCleartextTraffic"):
        check(app.get(android + key) == "false", key)
    if not debug:
        check("RendererProbe" not in app.get(android + "name", ""), "test plugin")
        visible = {p.get(android + "name") for p in root.findall("queries/package")}
        check("com.kakao.talk" in visible and
              not visible.intersection({"viva.republica.toss", "com.kakaobank.channel",
                                        "kvp.jjy.MispAndroid320"}), "app visibility")
        verified = [f for f in app.iter("intent-filter") if f.get(android + "autoVerify") == "true"]
        check(bool(verified) == (flavor == "production"), "app links")
        hosts = {d.get(android + "host") for f in verified for d in f.iter("data")} - {None}
        check(hosts == ({"app.sairo.agency"} if not suffix else set()), "link hosts")
        check(all(p.get(android + "name") != "android.permission.CAMERA"
                  for p in root.iter("uses-permission")), "permissions")
    with read_archive(apk) as archive:
        if debug:
            check(trial in archive.read("assets/flutter_assets/kernel_blob.bin"), "debug API origin")
        else:
            code = archive.read("lib/arm64-v8a/libapp.so")
            check((trial if suffix else production) in code, "release origin")
            if not suffix:
                check(trial not in code, "store isolation")
    print(f"{flavor} {mode} APK verified")


def verify_bundle():
    path = outputs / "bundle/productionRelease/app-production-release.aab"
    with read_archive(path) as bundle:
        check(not any(p.upper().startswith("META-INF/") and
                      p.upper().endswith((".RSA", ".EC", ".DSA", ".SF")) for p in bundle.namelist()),
              "unsigned AAB")
        check(bundle.read("BundleConfig.pb") and bundle.read("base/dex/classes.dex"), "AAB layout")
        # Encoded manifest includes a length-delimited package attribute.
        token = bytes([len(package)]) + package.encode()
        check(token in bundle.read("base/manifest/AndroidManifest.xml"), "AAB package")
        code = bundle.read("base/lib/arm64-v8a/libapp.so")
        check(production in code and trial not in code, "AAB origin")
    print("Production unsigned AAB verified")


check(os.environ["TEST_WEB_ORIGIN"].encode() == trial, "test host")
if sys.argv[1:] == ["debug"]:
    verify_apk("production", debug=True)
elif sys.argv[1:] == ["release"]:
    verify_apk("production")
    verify_apk("internal")
    verify_bundle()
else:
    raise SystemExit("Unknown verification target")
