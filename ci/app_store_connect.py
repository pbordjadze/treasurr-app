#!/usr/bin/env python3
"""The App Store Connect side of a TestFlight upload (.github/workflows/testflight.yml).

    app_store_connect.py identifier <bundle id> <name>   register the bundle id if it's missing
    app_store_connect.py capabilities <bundle id> <file> turn on what an entitlements file needs
    app_store_connect.py owner <bundle id>               make sure the owner gets every build, or
                                                         stop, saying why, if the app has no record
    app_store_connect.py testers <bundle id>             give every build to the people the owner
                                                         invited to this app alone

All of them can run again safely. `owner` keeps one internal group, "Owner", holding only the account
holder: internal testers get each build once Apple has processed it, without Beta App Review.
`testers` keeps a second one, "Testers", for people the owner added under Users and Access with the
Marketing role and access to this one app. It invites nobody to the account and takes nobody out.
No name or address is printed, because the logs are public.

Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and the `cryptography` package (ES256 tokens).
"""

import base64
import json
import os
import plistlib
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
GROUP = "Owner"
TESTERS = "Testers"
# The capability Apple wants on the bundle id for each entitlement the apps use.
CAPABILITIES = {
    "aps-environment": "PUSH_NOTIFICATIONS",
    "com.apple.developer.associated-domains": "ASSOCIATED_DOMAINS",
}


class APIError(Exception):
    pass


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def private_key():
    """The .p8 key, rebuilt from its base64 alone: one pasted on a phone can lose its line breaks."""
    from cryptography.hazmat.primitives.serialization import load_pem_private_key

    body = re.sub(r"-----[A-Z ]+-----|\s", "", os.environ["ASC_KEY_P8"])
    lines = "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
    pem = f"-----BEGIN PRIVATE KEY-----\n{lines}\n-----END PRIVATE KEY-----\n"
    return load_pem_private_key(pem.encode(), None)


def token(key):
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

    now = int(time.time())
    header = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    payload = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing = b64(json.dumps(header).encode()) + "." + b64(json.dumps(payload).encode())
    r, s = decode_dss_signature(key.sign(signing.encode(), ec.ECDSA(hashes.SHA256())))
    return signing + "." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


class Client:
    def __init__(self, key):
        self.key = key

    def call(self, method, path, body=None, query=None):
        url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
        request = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
        request.add_header("Authorization", "Bearer " + token(self.key))
        request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                raw = response.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as error:
            # Apple's detail can quote an address, so only its title is shown.
            try:
                titles = "; ".join(e.get("title", "") for e in json.loads(error.read()).get("errors", []))
            except ValueError:
                titles = error.reason
            raise APIError(f"{method} {path.split('/')[1]}: {error.code} {titles}") from None


def ensure_identifier(client, identifier, name):
    # The filter also matches longer identifiers, so compare each one.
    found = client.call("GET", "/bundleIds", query={"filter[identifier]": identifier, "limit": 200})["data"]
    if any(item["attributes"]["identifier"] == identifier for item in found):
        print(f"{identifier} is registered.")
        return
    client.call("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": identifier, "name": name, "platform": "IOS"}}})
    print(f"Registered {identifier}.")


def ensure_capabilities(client, identifier, path):
    with open(path, "rb") as file:
        entitlements = plistlib.load(file)
    unknown = sorted(set(entitlements) - set(CAPABILITIES))
    if unknown:
        raise APIError(f"{path} has {', '.join(unknown)}: add it to CAPABILITIES in this script")
    found = client.call("GET", "/bundleIds", query={"filter[identifier]": identifier, "limit": 200})["data"]
    bundle = next(item["id"] for item in found if item["attributes"]["identifier"] == identifier)
    on = {c["attributes"]["capabilityType"]
          for c in client.call("GET", f"/bundleIds/{bundle}/bundleIdCapabilities")["data"]}
    for entitlement in entitlements:
        capability = CAPABILITIES[entitlement]
        if capability not in on:
            client.call("POST", "/bundleIdCapabilities", {"data": {
                "type": "bundleIdCapabilities",
                "attributes": {"capabilityType": capability},
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle}}}}})
            print(f"Turned on {capability} for {identifier}.")


def find_app(client, identifier):
    for app in client.call("GET", "/apps", query={"filter[bundleId]": identifier})["data"]:
        if app["attributes"]["bundleId"] == identifier:
            return app["id"]
    raise APIError(f"there is no app record for {identifier}. Apple's API can't make one: "
                   "App Store Connect > Apps > + > New App, and choose this bundle ID")


def ensure_group(client, app, name):
    """The app's internal group with this name, which gets every build, and who is in it."""
    groups = client.call("GET", f"/apps/{app}/betaGroups", query={"limit": 200})["data"]
    group = next((g for g in groups
                  if g["attributes"]["name"] == name and g["attributes"]["isInternalGroup"]), None)
    if group is None:
        group = client.call("POST", "/betaGroups", {"data": {
            "type": "betaGroups",
            "attributes": {"name": name, "isInternalGroup": True, "hasAccessToAllBuilds": True},
            "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]
        print(f"Made the internal group {name}, which gets every build.")
    testers = client.call("GET", f"/betaGroups/{group['id']}/betaTesters", query={"limit": 200})["data"]
    return group["id"], {(t["attributes"].get("email") or "").lower() for t in testers}


def add_tester(client, group, user):
    client.call("POST", "/betaTesters", {"data": {
        "type": "betaTesters",
        "attributes": {"email": user["username"], "firstName": user.get("firstName") or "",
                       "lastName": user.get("lastName") or ""},
        "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group}]}}}})


def ensure_owner(client, app):
    group, present = ensure_group(client, app, GROUP)
    owners = [u["attributes"] for u in client.call("GET", "/users", query={"limit": 200})["data"]
              if "ACCOUNT_HOLDER" in u["attributes"]["roles"]]
    if not owners:
        raise APIError("the account holder isn't in the account's user list")
    for owner in owners:
        if owner["username"].lower() in present:
            continue
        add_tester(client, group, owner)
        print(f"Added the account holder to {GROUP}.")


def only_tests(client, app, kind, person):
    """Whether this user, or open invitation, has the Marketing role and this one app, nothing more."""
    if person["attributes"]["roles"] != ["MARKETING"] or person["attributes"].get("allAppsVisible"):
        return False
    apps = client.call("GET", f"/{kind}/{person['id']}/visibleApps", query={"limit": 200})["data"]
    return [a["id"] for a in apps] == [app]


def ensure_testers(client, app):
    users = client.call("GET", "/users", query={"limit": 200})["data"]
    people = [u["attributes"] for u in users if only_tests(client, app, "users", u)]
    invitations = client.call("GET", "/userInvitations", query={"limit": 200})["data"]
    waiting = sum(only_tests(client, app, "userInvitations", i) for i in invitations)
    added = 0
    if people:
        group, present = ensure_group(client, app, TESTERS)
        for person in people:
            if person["username"].lower() not in present:
                add_tester(client, group, person)
                added += 1
    print(f"{TESTERS}: {len(people)} in the group, {added} of them new. "
          f"{waiting} still have to accept the account invitation.")


def main(arguments):
    client = Client(private_key())
    match arguments:
        case ["identifier", identifier, name]:
            ensure_identifier(client, identifier, name)
        case ["capabilities", identifier, path]:
            ensure_capabilities(client, identifier, path)
            print(f"{identifier} has the capabilities it needs.")
        case ["owner", identifier]:
            ensure_owner(client, find_app(client, identifier))
            print(f"The owner gets every build of {identifier}.")
        case ["testers", identifier]:
            ensure_testers(client, find_app(client, identifier))
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except APIError as error:
        sys.exit(f"::error::App Store Connect: {error}")
