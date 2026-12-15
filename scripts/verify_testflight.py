"""Verify the IPA's TestFlight audience using only GET requests.

Run from the Codemagic post-publish hook. Pass --build and --version to
verify a previously uploaded build without needing an IPA.
"""
import argparse
import base64
import glob
import json
import os
import plistlib
import re
import subprocess
import tempfile
import textwrap
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

APP_ID = "6809024946"
BUNDLE_ID = "com.macrotime.tracker"
OWNER_GROUP = "5a512474-1f0c-4ca8-b3af-a018147c4e62"
OWNER_EMAIL = "macrotime.team@gmail.com"
APPLE = "https://api.appstoreconnect.apple.com"


class VerificationError(Exception):
    pass


def b64(value):
    return base64.urlsafe_b64encode(value).rstrip(b"=")


def jwt_signature(signature):
    # ES256 JWTs use fixed-width r and s, whereas OpenSSL emits DER.
    if len(signature) < 8 or signature[0] != 0x30 or signature[1] != len(signature) - 2:
        raise VerificationError("OpenSSL returned an invalid signature.")
    position = 2
    encoded = bytearray()
    for _ in range(2):
        if signature[position] != 0x02:
            raise VerificationError("OpenSSL returned an invalid signature.")
        count = signature[position + 1]
        start = position + 2
        number = int.from_bytes(signature[start:start + count], "big")
        encoded.extend(number.to_bytes(32, "big"))
        position = start + count
    return bytes(encoded)


def read_private_key(value):
    value = value.strip()
    if value.startswith("@file:"):
        with open(value[6:], encoding="utf-8") as key_file:
            value = key_file.read().strip()
    elif value.startswith("/") and "\n" not in value:
        with open(value, encoding="utf-8") as key_file:
            value = key_file.read().strip()
    if value.startswith('"'):
        value = json.loads(value)
    value = value.replace("\\r", "").replace("\\n", "\n").strip()

    if not value.startswith("-----BEGIN "):
        try:
            decoded = base64.b64decode("".join(value.split()), validate=True)
            if decoded.startswith(b"-----BEGIN "):
                value = decoded.decode("ascii").strip()
            elif decoded.startswith(b"0"):
                value = "-----BEGIN PRIVATE KEY-----\n" + value + "\n-----END PRIVATE KEY-----"
        except ValueError:
            pass

    match = re.fullmatch(r"-----BEGIN (PRIVATE KEY|EC PRIVATE KEY)-----(.+)-----END \1-----",
                         value, re.DOTALL)
    if not match:
        raise VerificationError("The integration did not supply a usable Apple private key format.")
    label, body = match.groups()
    normalized = textwrap.fill("".join(body.split()), width=64)
    return f"-----BEGIN {label}-----\n{normalized}\n-----END {label}-----\n"


class AppleClient:
    def __init__(self, key, key_id, issuer):
        self.key = key
        self.key_id = key_id
        self.issuer = issuer

    def token(self, path, method="GET"):
        now = int(time.time())
        claims = {
            "iat": now,
            "exp": now + 300,
            "aud": "appstoreconnect-v1",
        }
        if method == "GET":
            claims["scope"] = [f"GET {path}"]
        claims.update({"iss": self.issuer} if self.issuer else {"sub": "user"})
        header = {"alg": "ES256", "kid": self.key_id, "typ": "JWT"}
        content = b".".join(b64(json.dumps(part).encode()) for part in (header, claims))
        with tempfile.TemporaryDirectory() as folder:
            key_path = os.path.join(folder, "key.p8")
            with os.fdopen(os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as key_file:
                key_file.write(self.key)
            signature = subprocess.run(
                ["openssl", "dgst", "-sha256", "-sign", key_path],
                input=content, capture_output=True, check=False,
            )
        if signature.returncode:
            raise VerificationError("Could not sign the Apple API request.")
        return (content + b"." + b64(jwt_signature(signature.stdout))).decode()

    def get(self, path, params=None):
        query = "?" + urllib.parse.urlencode(params, safe="[],") if params else ""
        scoped_path = path + query
        request = urllib.request.Request(
            APPLE + scoped_path,
            headers={"Authorization": "Bearer " + self.token(scoped_path)},
        )
        # No redirects: never forward Apple's bearer token to another host.
        try:
            with urllib.request.build_opener(NoRedirect()).open(request, timeout=20) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            if error.code != 429 and error.code < 500:
                endpoint = re.sub(r"/[0-9a-f-]{16,}(?=/|$)", "/{id}", path)
                raise VerificationError(f"Apple rejected GET {endpoint} (HTTP {error.code}).") from None
            raise


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def ipa_version():
    files = glob.glob("build/ios/ipa/*.ipa")
    if len(files) != 1:
        raise VerificationError("Expected exactly one iOS IPA for this run.")
    with zipfile.ZipFile(files[0]) as ipa:
        apps = [
            path for path in ipa.namelist()
            if path.startswith("Payload/") and path.endswith(".app/Info.plist")
            and path.count("/") == 2
        ]
        if len(apps) != 1:
            raise VerificationError("Could not locate the main app plist in the IPA.")
        info = plistlib.loads(ipa.read(apps[0]))
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        raise VerificationError("The IPA belongs to a different app.")
    return info["CFBundleShortVersionString"], info["CFBundleVersion"]


def verify_preflight(client):
    groups = client.get(f"/v1/apps/{APP_ID}/betaGroups", {
        "fields[betaGroups]": "name,isInternalGroup,hasAccessToAllBuilds,publicLinkEnabled",
        "limit": "200",
    })
    if groups.get("links", {}).get("next"):
        raise VerificationError("Could not verify all TestFlight groups.")
    owner = next((group for group in groups["data"] if group["id"] == OWNER_GROUP), None)
    if owner is None:
        raise VerificationError("The MacroTime Owner group was not found.")
    attributes = owner["attributes"]
    if (attributes.get("name") != "MacroTime Owner"
            or attributes.get("isInternalGroup") is not True
            or attributes.get("publicLinkEnabled") is True):
        raise VerificationError("MacroTime Owner must be an internal group without a public link.")
    for group in groups["data"]:
        if group["id"] == OWNER_GROUP:
            continue
        attributes = group["attributes"]
        if (attributes.get("hasAccessToAllBuilds") is True
                or (attributes.get("isInternalGroup") is True
                    and attributes.get("hasAccessToAllBuilds") is not False)):
            raise VerificationError("Another TestFlight group may have automatic access to the new build.")
    testers = client.get(f"/v1/betaGroups/{OWNER_GROUP}/betaTesters", {
        "fields[betaTesters]": "email,state",
        "limit": "2",
    })
    emails = [tester["attributes"].get("email", "").strip().lower() for tester in testers["data"]]
    if testers.get("links", {}).get("next") or emails != [OWNER_EMAIL]:
        raise VerificationError("The owner group does not have the expected sole tester.")
    automatic = owner["attributes"].get("hasAccessToAllBuilds") is True
    print(f"TestFlight preflight verified. Sole owner-group tester: {OWNER_EMAIL}. "
          f"Owner group auto-distribution: {'enabled' if automatic else 'disabled'}.", flush=True)


def verify(client, version, number):
    response = client.get("/v1/builds", {
        "filter[app]": APP_ID,
        "filter[version]": number,
        "filter[preReleaseVersion.version]": version,
        "filter[preReleaseVersion.platform]": "IOS",
        "limit": "2",
    })
    builds = response["data"]
    if not builds:
        return "Apple has not listed the build yet."
    if len(builds) != 1:
        raise VerificationError("Apple returned multiple builds for that version.")
    build = builds[0]
    attributes = build["attributes"]
    state = attributes["processingState"]
    if attributes["expired"] or state in {"FAILED", "INVALID"}:
        raise VerificationError(f"Apple reported an expired or rejected build ({state}).")
    if state != "VALID":
        return f"Apple processing state is {state}."

    path = "/v1/builds/" + build["id"]
    detail = client.get(path + "/buildBetaDetail")["data"]["attributes"]
    state = detail["internalBuildState"]
    if state in {"MISSING_EXPORT_COMPLIANCE", "EXPORT_COMPLIANCE_MISSING",
                 "PROCESSING_EXCEPTION", "EXPIRED"}:
        raise VerificationError(f"Apple reported {state} for internal testing.")
    groups = client.get(path, {
        "include": "betaGroups",
        "fields[builds]": "betaGroups",
        "fields[betaGroups]": "name,isInternalGroup",
        "limit[betaGroups]": "2",
    })
    linkage = groups["data"]["relationships"]["betaGroups"]
    assigned = linkage["data"]
    if len(assigned) > 1 or linkage.get("links", {}).get("next"):
        raise VerificationError("The build is assigned to multiple TestFlight groups.")
    if assigned and assigned[0]["id"] != OWNER_GROUP:
        raise VerificationError("The build is assigned to a different TestFlight group.")
    if client.get(path + "/individualTesters", {"limit": "1"})["data"]:
        raise VerificationError("The build has at least one individual tester.")
    if not assigned:
        return f"Waiting for the owner group assignment ({state})."
    owner = next(
        (group for group in groups.get("included", []) if group["id"] == OWNER_GROUP),
        None,
    )
    if (not owner or owner["attributes"].get("name") != "MacroTime Owner"
            or owner["attributes"].get("isInternalGroup") is not True):
        raise VerificationError("Apple did not confirm the owner group is internal.")
    testers = client.get(f"/v1/betaGroups/{OWNER_GROUP}/betaTesters", {
        "fields[betaTesters]": "email,state",
        "limit": "2",
    })["data"]
    if [tester["attributes"].get("email", "").strip().lower() for tester in testers] != [OWNER_EMAIL]:
        raise VerificationError("The owner group does not have the expected sole tester.")
    if state not in {"IN_BETA_TESTING", "READY_FOR_BETA_TESTING"}:
        return f"Waiting for Apple to enable internal testing ({state})."
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight", action="store_true")
    parser.add_argument("--version")
    parser.add_argument("--build")
    parser.add_argument("--wait-seconds", type=int, default=360)
    options = parser.parse_args()
    if options.preflight and (options.version or options.build):
        parser.error("--preflight does not take an app version or build number")
    if bool(options.version) != bool(options.build):
        parser.error("--version and --build must be supplied together")

    # Prefer a dedicated verifier key if one is configured. Otherwise reuse the
    # publishing integration only if Codemagic exposes it to this build step.
    key = os.getenv("TESTFLIGHT_VERIFIER_PRIVATE_KEY")
    if key:
        key_id = os.getenv("TESTFLIGHT_VERIFIER_KEY_ID")
        issuer = os.getenv("TESTFLIGHT_VERIFIER_ISSUER_ID")
    elif os.getenv("APP_STORE_CONNECT_PRIVATE_KEY"):
        key = os.getenv("APP_STORE_CONNECT_PRIVATE_KEY")
        key_id = os.getenv("APP_STORE_CONNECT_KEY_IDENTIFIER")
        issuer = os.getenv("APP_STORE_CONNECT_ISSUER_ID")
    else:
        key = os.getenv("APP_STORE_CONNECT_PUBLISHER_PRIVATE_KEY")
        key_id = os.getenv("APP_STORE_CONNECT_PUBLISHER_KEY_IDENTIFIER", "5U7UV4RY69")
        issuer = os.getenv("APP_STORE_CONNECT_PUBLISHER_ISSUER_ID", "51d65e8a-4ad2-47ad-a99b-e78cd7c78efd")
    if not key or not key_id:
        message = "Apple API credentials are not available to this step."
        if options.build or options.preflight:
            raise VerificationError(message)
        print(f"TestFlight audience unverified: {message}", flush=True)
        return

    client = AppleClient(read_private_key(key), key_id, issuer)
    if options.preflight:
        verify_preflight(client)
        return
    version, number = (options.version, options.build) if options.build else ipa_version()
    deadline = time.monotonic() + max(0, options.wait_seconds)
    while True:
        try:
            pending = verify(client, version, number)
        except urllib.error.HTTPError as error:
            pending = f"Apple temporarily unavailable (HTTP {error.code})."
        except (urllib.error.URLError, TimeoutError):
            pending = "Apple temporarily unavailable."
        if pending is None:
            print(f"TestFlight verified: {version} ({number}) is ready only for {OWNER_EMAIL}.", flush=True)
            return
        print(f"TestFlight {version} ({number}): {pending}", flush=True)
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise VerificationError("Verification timed out. The upload may still be processing.")
        time.sleep(min(25, remaining))


if __name__ == "__main__":
    try:
        main()
    except VerificationError as error:
        raise SystemExit(f"TestFlight verification: {error}") from None
    except (KeyError, TypeError, ValueError, OSError) as error:
        raise SystemExit(f"TestFlight verification could not complete ({type(error).__name__}).") from None
