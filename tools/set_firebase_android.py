#!/usr/bin/env python3
"""Puts the Firebase Android apps into the app, for friends' invites on the phone.

    tools/set_firebase_android.py google-services.json

Get the file from the Firebase console (docs/PUSH_SETUP.md). It must hold both
packages: the test APK's and the Play Store app's.
"""
import json
import pathlib
import sys
from xml.sax.saxutils import escape

ROOT = pathlib.Path(__file__).resolve().parent.parent
PACKAGES = {"debug": "com.rsludo.game.debug", "release": "com.rssmart.rsludo"}


def main() -> None:
    data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
    if "private_key" in data:
        sys.exit("This is the service account's secret key, not google-services.json. Keep it out of the code.")
    project = data["project_info"]
    want = json.loads((ROOT / "server/firebase-web-config.json").read_text())["projectId"]
    if project["project_id"] != want:
        sys.exit(f"This file is for the project {project['project_id']}, but the server uses {want}")
    clients = {c["client_info"]["android_client_info"]["package_name"]: c for c in data["client"]}
    missing = [p for p in PACKAGES.values() if p not in clients]
    if missing:
        sys.exit("Not in this file: " + ", ".join(missing))
    for variant, package in PACKAGES.items():
        client = clients[package]
        values = {
            "google_app_id": client["client_info"]["mobilesdk_app_id"],
            "google_api_key": client["api_key"][0]["current_key"],
            "gcm_defaultSenderId": project["project_number"],
            "project_id": project["project_id"],
        }
        path = ROOT / f"addons/rsludo_ads/android/src/{variant}/res/values/firebase.xml"
        head = path.read_text(encoding="utf-8").split("<resources>")[0]
        rows = "".join(f'    <string name="{k}" translatable="false">{escape(v)}</string>\n' for k, v in values.items())
        path.write_text(head + "<resources>\n" + rows + "</resources>\n", encoding="utf-8")
        print(f"{variant}: {package} -> {values['google_app_id']}")


if __name__ == "__main__":
    main()
