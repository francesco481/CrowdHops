#!/usr/bin/env python3
"""Instalare locală Mesh (lab/flutter_app) pe telefoane conectate prin USB.
Selecție anonimă (tip + OS, fără nume/serial), build APK și iOS semnat, verificări, upgrade fără ștergerea datelor.
Utilizare:  ./Instaleaza-Mesh.command            (meniu)
            ./Instaleaza-Mesh.command all|ios|android   (toate / doar iPhone-urile / doar Android-urile conectate)
            ./Instaleaza-Mesh.command check       (doar build + verificări, fără instalare)
"""
import json, os, plistlib, shutil, subprocess, sys, zipfile
from pathlib import Path

APP = Path(__file__).resolve().parent / "lab/flutter_app"
APK = APP / "build/app/outputs/flutter-apk/app-release.apk"
IOSAPP = APP / "build/ios/iphoneos/Runner.app"
os.environ["PATH"] += ":/opt/homebrew/bin:/usr/local/bin:" + str(Path.home() / "Library/Android/sdk/platform-tools")

def run(args, hint, capture=True):
    if not shutil.which(args[0]):
        sys.exit(f"Lipsește {args[0]}. {hint}")
    r = subprocess.run(args, cwd=APP, stdout=subprocess.PIPE if capture else None, stderr=subprocess.PIPE, text=True, errors="replace")
    if r.returncode:
        first = next((l for l in (r.stderr or "").splitlines() if "error" in l.lower()), "").strip()[:200]
        sys.exit(f"Comanda «{' '.join(args[:3])}» a eșuat (cod {r.returncode}). {first}\n{hint}")
    return r.stdout or ""

def devices():
    out = run(["flutter", "devices", "--machine"], "Verifică flutter doctor.")
    data = json.loads(out[out.index("["):])          # ignoră eventuale linii text înainte de JSON
    phones = []
    for d in data:
        if d.get("emulator"): continue
        tp = d.get("targetPlatform", "")
        if tp.startswith("android"): phones.append(("android", d["id"], d.get("sdk", "Android")))
        elif tp == "ios": phones.append(("ios", d["id"], d.get("sdk", "iOS")))
    return phones

def build_android():
    print("Build APK release (semnat cu cheia de depanare locală)…", flush=True)
    run(["flutter", "build", "apk", "--release"], "Verifică SDK-ul Android și flutter doctor.", capture=False)
    if not zipfile.is_zipfile(APK): sys.exit("APK lipsă.")
    with zipfile.ZipFile(APK) as z:
        names = set(z.namelist())
        if not {"AndroidManifest.xml", "classes.dex"} <= names or z.testzip(): sys.exit("APK deteriorat.")
    print("✓ APK verificat (structură și integritate).")

def build_ios():
    print("Build iOS release semnat…", flush=True)
    run(["flutter", "build", "ios", "--release"], "Deschide ios/Runner.xcworkspace → Signing & Capabilities și verifică echipa.", capture=False)
    with open(IOSAPP / "Info.plist", "rb") as f: p = plistlib.load(f)
    need = ["NSBluetoothAlwaysUsageDescription", "NSCameraUsageDescription"]
    missing = [k for k in need if k not in p] + ([] if {"bluetooth-central", "bluetooth-peripheral"} <= set(p.get("UIBackgroundModes", [])) else ["UIBackgroundModes"])
    if missing: sys.exit(f"Info.plist incomplet: {missing}")
    if not (IOSAPP / "_CodeSignature").is_dir(): sys.exit("Aplicația iOS nu este semnată.")
    print("✓ Runner.app semnat; permisiuni BLE/cameră și moduri de fundal BLE prezente.")

def install(kind, dev_id):
    if kind == "android":
        out = run(["adb", "-s", dev_id, "install", "-r", str(APK)], "Acceptă depanarea USB și instalarea pe telefon.")
        if "Success" not in out: sys.exit("Android nu a confirmat instalarea.")
    else:
        r = subprocess.run(["xcrun", "devicectl", "device", "install", "app", "--device", dev_id, str(IOSAPP)], cwd=APP, capture_output=True, text=True, errors="replace")
        if r.returncode == 0: return
        if "0xe8008012" in (r.stdout + r.stderr):
            # iPhone nou: profilul gratuit nu îl include ⇒ build Xcode pentru acest telefon cu înregistrare automată
            print("  iPhone nou: îl înregistrez în profilul de semnare (Xcode)…", flush=True)
            run(["xcodebuild", "-workspace", "ios/Runner.xcworkspace", "-scheme", "Runner", "-configuration", "Release",
                 "-destination", f"id={dev_id}", "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration",
                 "-derivedDataPath", "build/xc", "build"],
                "Deblochează iPhone-ul, acceptă Trust și lasă Xcode să pregătească telefonul (Window › Devices and Simulators).")
            run(["xcrun", "devicectl", "device", "install", "app", "--device", dev_id, str(APP / "build/xc/Build/Products/Release-iphoneos/Runner.app")],
                "Reîncearcă după ce telefonul apare ca pregătit în Xcode.")
            return
        run(["xcrun", "devicectl", "device", "install", "app", "--device", dev_id, str(IOSAPP)],
            "iPhone deblocat, Trust acceptat, Developer Mode activ; la prima instalare: Setări › General › VPN și gestionare dispozitive › Încredere. Eroare 3002 «maximum number of installed apps»: profilul Apple gratuit permite 3 aplicații de dezvoltare per iPhone — șterge una veche.")

def main():
    if not (APP / "lib/main.dart").exists(): sys.exit("Păstrează scriptul în investigatie/, lângă lab/.")
    phones = devices()
    arg = sys.argv[1] if len(sys.argv) > 1 else None
    if arg == "check":
        build_android(); build_ios(); print("Verificare terminată, nimic instalat."); return
    if not phones: sys.exit("Niciun telefon conectat. Conectează prin USB, deblochează și acceptă Trust / depanarea USB.")
    for i, (k, _, sdk) in enumerate(phones, 1): print(f"{i}  {'iPhone' if k == 'ios' else 'Android'} · {sdk}")
    sel = arg or input("Alege numerele (ex. 1,3) sau «all» > ").strip()
    if sel in ("ios", "android"): chosen = [p for p in phones if p[0] == sel]
    elif sel == "all": chosen = phones
    else: chosen = [phones[int(x) - 1] for x in sel.split(",") if x.strip().isdigit() and 0 < int(x) <= len(phones)]
    if not chosen: sys.exit("Nicio selecție validă.")
    kinds = {k for k, _, _ in chosen}
    if "android" in kinds: build_android()
    if "ios" in kinds: build_ios()
    failed = 0
    for n, (k, dev, sdk) in enumerate(chosen, 1):
        print(f"Instalez pe telefonul {n} ({'iPhone' if k == 'ios' else 'Android'} · {sdk}) — upgrade, datele rămân…", flush=True)
        try: install(k, dev); print("  ✓ instalat")
        except SystemExit as e: failed += 1; print(f"  ✗ {e}")          # continuă cu celelalte telefoane
    if failed: sys.exit(f"{failed} din {len(chosen)} telefoane nu au fost instalate (vezi mesajele de mai sus).")
    print("Gata. Deschide «Mesh Chat», scrie-ți numele, acceptă Bluetooth. Toate telefoanele intră automat în camera Public.")

if __name__ == "__main__":
    main()
