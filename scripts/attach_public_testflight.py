"""Attach this workflow's IPA to the existing public MacroTime beta group."""

import argparse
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


def attach(client, build_id, group_id):
    path = f"/v1/builds/{build_id}/betaGroups"
    params = {"fields[betaGroups]": "name,isInternalGroup", "limit": "200"}
    groups = client.get(path, params)["data"]
    if any(group["id"] == group_id for group in groups):
        return
    relationship = f"/v1/builds/{build_id}/relationships/betaGroups"
    body = json.dumps({"data": [{"type": "betaGroups", "id": group_id}]}).encode()
    request = urllib.request.Request(
        APPLE + relationship, data=body, method="POST",
        headers={
            "Authorization": "Bearer " + client.token(relationship, "POST"),
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.build_opener(NoRedirect()).open(request, timeout=20):
            pass
    except urllib.error.HTTPError as error:
        raise VerificationError(f"Apple rejected the external group attachment (HTTP {error.code}).") from None
    if not any(group["id"] == group_id for group in client.get(path, params)["data"]):
        raise VerificationError("Apple did not confirm the external group attachment.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight", action="store_true")
    args = parser.parse_args()
    client = publishing_client()
    group_id = public_group(client)
    if args.preflight:
        print("Verified the external group for the existing public MacroTime invite.")
        return
    version, number = ipa_version()
    build_id = processed_build(client, version, number)
    attach(client, build_id, group_id)
    detail = client.get(f"/v1/builds/{build_id}/buildBetaDetail")["data"]["attributes"]
    print(f"Public invite group now includes {version} ({number}). "
          f"Apple external testing status: {detail['externalBuildState']}.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (VerificationError, urllib.error.URLError, KeyError, ValueError) as error:
        raise SystemExit(f"Public TestFlight release: {error}") from None
