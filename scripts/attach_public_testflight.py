"""Attach this workflow's IPA to the existing public MacroTime beta group."""

import argparse
from datetime import datetime
import json
import os
import time
import urllib.error
import urllib.request

from verify_testflight import (
    APP_ID, APPLE, AppleClient, NoRedirect, VerificationError, ipa_version, read_private_key,
)

PUBLIC_LINK = "https://testflight.apple.com/join/H7qEsCy7"


def publishing_client():
    key = os.getenv("APP_STORE_CONNECT_PRIVATE_KEY")
    if key:
        key_id = os.getenv("APP_STORE_CONNECT_KEY_IDENTIFIER")
        issuer = os.getenv("APP_STORE_CONNECT_ISSUER_ID")
    else:
        key = os.getenv("APP_STORE_CONNECT_PUBLISHER_PRIVATE_KEY")
        key_id = os.getenv("APP_STORE_CONNECT_PUBLISHER_KEY_IDENTIFIER", "5U7UV4RY69")
        issuer = os.getenv(
            "APP_STORE_CONNECT_PUBLISHER_ISSUER_ID", "51d65e8a-4ad2-47ad-a99b-e78cd7c78efd"
        )
    if not key or not key_id:
        raise VerificationError("The publishing integration did not supply Apple credentials.")
    return AppleClient(read_private_key(key), key_id, issuer)


def public_group(client):
    groups = client.get(f"/v1/apps/{APP_ID}/betaGroups", {
        "fields[betaGroups]": "name,isInternalGroup,publicLinkEnabled,publicLink",
        "limit": "200",
    })
    matches = [
        item for item in groups["data"]
        if item["attributes"].get("publicLink") == PUBLIC_LINK
        and item["attributes"].get("publicLinkEnabled") is True
        and item["attributes"].get("isInternalGroup") is False
    ]
    if len(matches) != 1 or groups.get("links", {}).get("next"):
        raise VerificationError("Could not verify the existing public MacroTime beta group.")
    return matches[0]["id"]


def processed_build(client, version, number):
    deadline = time.monotonic() + 720
    while True:
        builds = client.get("/v1/builds", {
            "filter[app]": APP_ID,
            "filter[version]": number,
            "filter[preReleaseVersion.version]": version,
            "filter[preReleaseVersion.platform]": "IOS",
            "limit": "2",
        })["data"]
        if len(builds) > 1:
            raise VerificationError("Apple returned multiple builds for the uploaded IPA.")
        if builds:
            build = builds[0]
            attributes = build["attributes"]
            state = attributes["processingState"]
            if attributes["expired"] or state in {"FAILED", "INVALID"}:
                raise VerificationError(f"Apple reported an unavailable build ({state}).")
            if attributes.get("buildAudienceType") == "INTERNAL_ONLY":
                raise VerificationError("Apple marked the new build as internal-only.")
            if state == "VALID":
                return build["id"]
        if time.monotonic() >= deadline:
            raise VerificationError("Apple is still processing the new build.")
        time.sleep(20)


def uploaded_build(client):
    earliest = datetime.fromisoformat("2026-12-15T11:34:00+00:00")
    latest = datetime.fromisoformat("2026-12-15T11:42:12+00:00")
    builds = client.get("/v1/builds", {
        "filter[app]": APP_ID,
        "filter[preReleaseVersion.version]": "1.0.1",
        "filter[preReleaseVersion.platform]": "IOS",
        "sort": "-uploadedDate",
        "limit": "25",
    })["data"]
    matches = [build for build in builds if earliest <= datetime.fromisoformat(
        build["attributes"]["uploadedDate"].replace("Z", "+00:00")) <= latest]
    if len(matches) != 1:
        raise VerificationError("Could not uniquely identify the IPA from the preceding upload.")
    build = matches[0]["attributes"]
    number = build["version"]
    print(f"Identified the uploaded build 1.0.1 ({number}).", flush=True)
    return "1.0.1", number


def write(client, path, data, method="POST"):
    request = urllib.request.Request(
        APPLE + path, data=json.dumps({"data": data}).encode(), method=method,
        headers={
            "Authorization": "Bearer " + client.token(path, method),
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.build_opener(NoRedirect()).open(request, timeout=20):
            pass
    except urllib.error.HTTPError as error:
        try:
            issues = json.load(error).get("errors", [])
            codes = ", ".join(issue.get("code", "unknown") for issue in issues)
        except ValueError:
            codes = "unknown"
        raise VerificationError(f"Apple rejected {method} (HTTP {error.code}, {codes}).") from None


def attach(client, build_id, group_id):
    path = f"/v1/betaGroups/{group_id}/relationships/builds"

    def present():
        page = client.get(path, {"limit": "200"})
        if page.get("links", {}).get("next"):
            raise VerificationError("Could not verify all builds in the target group.")
        return any(build["id"] == build_id for build in page["data"])

    if not present():
        write(client, path, [{"type": "builds", "id": build_id}])
    if not present():
        raise VerificationError("Apple did not confirm the external group attachment.")


def beta_detail(client, build_id):
    return client.get(f"/v1/builds/{build_id}/buildBetaDetail")["data"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight", action="store_true")
    parser.add_argument("--recover", choices=("identify", "attach", "submit", "verify"))
    args = parser.parse_args()
    client = publishing_client()
    group_id = public_group(client)
    if args.preflight:
        print("Verified the external group for the existing public MacroTime invite.")
        return
    version, number = uploaded_build(client) if args.recover else ipa_version()
    if args.recover == "identify":
        return
    build_id = processed_build(client, version, number)
    if args.recover in (None, "attach"):
        attach(client, build_id, group_id)
        print(f"Verified {version} ({number}) in the public invite group.", flush=True)
        return
    detail = beta_detail(client, build_id)
    state = detail["attributes"]["externalBuildState"]
    if args.recover == "submit" and state == "READY_FOR_BETA_SUBMISSION":
        write(client, "/v1/betaAppReviewSubmissions", {
            "type": "betaAppReviewSubmissions",
            "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
        })
        print("Apple accepted the submission for external TestFlight review.", flush=True)
    if args.recover == "verify" and state != "IN_BETA_TESTING":
        raise VerificationError(f"Apple external testing status: {state}.")
    detail = detail["attributes"]
    print(f"Public invite group now includes {version} ({number}). "
          f"Apple external testing status: {detail['externalBuildState']}.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (VerificationError, urllib.error.URLError, KeyError, ValueError) as error:
        raise SystemExit(f"Public TestFlight release: {error}") from None
