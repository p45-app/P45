#!/usr/bin/env python3
"""Forny en privat P45-installasjon med Xcode på macOS."""
from contextlib import contextmanager, nullcontext
import argparse
import datetime as dt
import fcntl
import json
import hashlib
import hmac
import secrets
import socket
import socketserver
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import time

BASE = Path.home() / "Library/Application Support/P45-signering"
CONFIG = BASE / "oppsett.json"
STATE = BASE / "installasjon.json"
LOG = BASE / "signering.log"
LABEL = "no.p45.xcode-signering"
AGENT = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
DOMAIN = "gui/" + str(os.getuid())
SCRIPT = BASE / "p45_signering.py"
XCODE = "/usr/bin/xcodebuild"
XCRUN = "/usr/bin/xcrun"
DAY = 86400
PAIRING = BASE / "pairing.xcconfig"
SERVICE = LABEL + ".bonjour"
SERVICE_AGENT = AGENT.with_name(SERVICE + ".plist")
RESULT = BASE / "last-attempt.json"
POLICY = BASE / "renewal-policy.json"


def stamp(epoch):
    return dt.datetime.fromtimestamp(epoch).astimezone().strftime("%d.%m.%Y %H:%M %Z")


def note(message):
    print(message, flush=True)
    if LOG.exists() and LOG.stat().st_size > 512_000:
        LOG.replace(LOG.with_suffix(".forrige.log"))
    with LOG.open("a") as file:
        file.write(f"{stamp(time.time())}  {message}\n")


def atomic_write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
        tmp = Path(file.name)
        file.write(data)
    tmp.replace(path)


def save(path, obj):
    atomic_write(path, json.dumps(obj, indent=2).encode())


def load(path):
    return json.loads(path.read_text()) if path.exists() else {}


def run(args, *, binary=False):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        output = (result.stdout + result.stderr).decode(errors="replace").splitlines()
        errors = [line for line in output if "error:" in line.lower()]
        details = "\n".join((errors + output[-12:])[-22:])
        raise RuntimeError(f"{Path(args[0]).name} feilet ({result.returncode}).\n{details}")
    return result.stdout if binary else result.stdout.decode(errors="replace")


def pick_project(folder):
    if folder is None:
        folder = Path.cwd()
        if not (folder / "OpenBlue.xcodeproj").is_dir():
            choice = run(["/usr/bin/osascript", "-e",
                          'POSIX path of (choose folder with prompt "Velg P45-mappen som inneholder OpenBlue.xcodeproj")'])
            folder = Path(choice.strip())
    project = folder.expanduser().resolve()
    if project.suffix != ".xcodeproj":
        project = project / "OpenBlue.xcodeproj"
    if not (project / "project.pbxproj").is_file():
        raise RuntimeError(f"Fant ikke P45-prosjektet i {project}")
    return project


def select_phone(project):
    output = run([XCODE, "-project", str(project), "-scheme", "OpenBlue", "-showdestinations"])
    available = output.split("Ineligible destinations")[0]
    phones = []
    for line in available.splitlines():
        if not re.search(r"platform:\s*iOS\s*,", line):
            continue
        device = re.search(r"\bid:\s*([A-Fa-f0-9-]{20,})\s*[,}]", line)
        name = re.search(r"\bname:\s*(.*?)\s*}", line)
        if device and name and device[1] not in [item[0] for item in phones]:
            phones.append((device[1], name[1]))
    if not phones:
        raise RuntimeError("Xcode ser ingen fysisk iOS-enhet for P45. Koble til med kabel, lås opp og sjekk Window → Devices and Simulators i Xcode.")
    for index, (_, name) in enumerate(phones, 1):
        print(f"{index}. {name}")
    answer = input("Velg iPhone (nummer): ").strip()
    if not answer.isdigit() or not 1 <= int(answer) <= len(phones):
        raise RuntimeError("Ugyldig enhetsvalg.")
    return phones[int(answer) - 1][0]


def bundle_info(bundle):
    with (bundle / "Info.plist").open("rb") as file:
        return plistlib.load(file)


def profile_expiry(bundle, device):
    profile = plistlib.loads(run(["/usr/bin/security", "cms", "-D", "-i",
                                  str(bundle / "embedded.mobileprovision")], binary=True))
    if device.lower() not in [d.lower() for d in profile.get("ProvisionedDevices", [])]:
        raise RuntimeError(f"Profilen for {bundle.name} omfatter ikke valgt iPhone.")
    return profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc).timestamp()


def pairing_key():
    return PAIRING.read_text().split("=", 1)[1].strip()


def renewal_days():
    return load(POLICY).get("days", 3)


def project_team(config):
    text = (Path(config["project"]) / "project.pbxproj").read_text()
    teams = set(re.findall(r'\bDEVELOPMENT_TEAM\s*=\s*"?([A-Z0-9]{10})"?\s*;', text))
    return teams.pop() if len(teams) == 1 else None


def matches_profile(profile, team, bundle, device):
    rights = profile.get("Entitlements", {})
    return (profile.get("TeamIdentifier") == [team]
            and rights.get("get-task-allow") is True
            and rights.get("application-identifier") in (team + "." + bundle, team + "." + bundle + ".widgets")
            and device.lower() in [item.lower() for item in profile.get("ProvisionedDevices", [])])


def profile_caches():
    library = Path.home() / "Library"
    return [library / "Developer/Xcode/UserData/Provisioning Profiles",
            library / "MobileDevice/Provisioning Profiles"]


def restore_profiles():
    for index, directory in enumerate(profile_caches()):
        backup = BASE / "profile-backup" / str(index)
        for saved in backup.glob("*.mobileprovision"):
            if saved.is_symlink() or not saved.is_file():
                continue
            directory.mkdir(parents=True, exist_ok=True)
            target = directory / saved.name
            try:
                # Never overwrite a profile Xcode downloaded during the build.
                os.link(saved, target)
            except FileExistsError:
                if target.is_symlink() or target.read_bytes() != saved.read_bytes():
                    archive = BASE / "profile-backup" / "replaced"
                    archive.mkdir(parents=True, exist_ok=True)
                    saved.rename(archive / (secrets.token_hex(8) + "-" + saved.name))
                    continue
            saved.unlink()


@contextmanager
def fresh_profiles(config, old):
    team = project_team(config)
    if not team or not old.get("bundle") or old.get("device") != config["device"]:
        note("Uklart team eller enhet. Lar lokale profiler ligge.")
        yield
        return
    count = 0
    try:
        for index, directory in enumerate(profile_caches()):
            for path in directory.glob("*.mobileprovision"):
                if path.is_symlink() or not path.is_file():
                    continue
                original = path.stat()
                try:
                    profile = plistlib.loads(run(["/usr/bin/security", "cms", "-D", "-i", str(path)], binary=True))
                except (RuntimeError, plistlib.InvalidFileException, ValueError):
                    continue
                if not matches_profile(profile, team, old["bundle"], config["device"]):
                    continue
                backup = BASE / "profile-backup" / str(index)
                backup.mkdir(parents=True, exist_ok=True)
                if path.stat() != original:
                    continue
                path.rename(backup / path.name)
                count += 1
        note(f"Fornyelse. La til side {count} lokale P45-profiler før Xcode-bygg.")
        yield
    finally:
        restore_profiles()


def record_result(result):
    save(RESULT, {"result": result, "at": time.time()})


def install(config, first=False, automatic=False, force=False):
    old = load(STATE)
    now = time.time()
    days = renewal_days()
    if not first and automatic and not days:
        note("Automatisk fornyelse er slått av i P45.")
        return
    if not first and not force and days and old.get("device") == config["device"] and old.get("expires", 0) > now + days * DAY:
        note(f"Sjekk fullført. Neste fornyelsesforsøk fra {stamp(old['expires'] - days * DAY)}.")
        return
    if not first:
        record_result("building")
    note("Bygger og signerer P45 og widgeten med Xcode.")
    if force or (automatic and not first):
        prefix = "automatic-" if automatic else "manual-"
        with tempfile.TemporaryDirectory(prefix=prefix, dir=BASE) as folder:
            build_and_install(config, old, first, automatic, Path(folder), refresh=True)
    else:
        build_and_install(config, old, first, automatic, BASE)


def build_and_install(config, old, first, automatic, build_root, refresh=False):
    products = build_root / "produkter"
    with fresh_profiles(config, old) if refresh else nullcontext():
        run([XCODE, "-project", config["project"], "-scheme", "OpenBlue", "-configuration", "Debug",
             "-destination", "id=" + config["device"], "-destination-timeout", "30",
             "-xcconfig", str(PAIRING), "-derivedDataPath", str(build_root / "DerivedData"), "-allowProvisioningUpdates",
             "-allowProvisioningDeviceRegistration", "CONFIGURATION_BUILD_DIR=" + str(products), "build"])
    app = products / "OpenBlue.app"
    widget = app / "PlugIns/P45Widgets.appex"
    if not widget.is_dir():
        raise RuntimeError("Fant ikke den innebygde P45-widgeten. Installasjonen ble avbrutt.")
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)])
    info = bundle_info(app)
    if info.get("P45PairingKey") != pairing_key():
        raise RuntimeError("Choose the P45 0.14.0 project or newer in setup.")
    bundle_id = info["CFBundleIdentifier"]
    same_phone = old.get("device") == config["device"]
    if same_phone and old["bundle"] != bundle_id:
        raise RuntimeError(f"Prosjektets bundle-ID ({bundle_id}) avviker fra forrige installasjon ({old['bundle']}). Sjekk identiteten i Xcode.")
    expires = min(profile_expiry(part, config["device"]) for part in (app, widget))
    if expires <= time.time():
        raise RuntimeError("Xcode leverte en utløpt profil. Åpne Signing & Capabilities i Xcode.")
    if not first and same_phone and expires <= old["expires"]:
        note(f"Xcode gjenbrukte en profil. Utløp er fortsatt {stamp(old['expires'])}. Prøver igjen ved neste kjøring.")
        return
    if not first:
        record_result("installing")
    note(f"Installerer {bundle_id} på valgt enhet. Tidligste profilutløp er {stamp(expires)}.")
    run([XCRUN, "devicectl", "device", "install", "app", "--timeout", "180", "--device", config["device"], str(app)])
    installed = time.time()
    extended = same_phone and expires > old["expires"]
    last_automatic = old.get("last_automatic") if same_phone else None
    save(STATE, {"bundle": bundle_id, "device": config["device"], "installed": installed,
                 "expires": expires, "last_automatic": installed if extended and automatic else last_automatic})
    if extended:
        note(f"Fornyet og installert. Nytt utløp er {stamp(expires)}.")
    else:
        note(f"Installert. Profilene dekker app og widget til {stamp(expires)}.")


def agent_loaded(label=LABEL):
    return subprocess.run(["/bin/launchctl", "print", DOMAIN + "/" + label],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def setup(folder):
    project = pick_project(folder)
    device = select_phone(project)
    config = {"project": str(project), "device": device}
    if not PAIRING.exists():
        atomic_write(PAIRING, ("P45_PAIRING_KEY = " + secrets.token_hex(32) + "\n").encode())
    install(config, first=True)
    save(RESULT, {})
    save(CONFIG, config)
    if Path(__file__).resolve() != SCRIPT:
        atomic_write(SCRIPT, Path(__file__).read_bytes())
    AGENT.parent.mkdir(parents=True, exist_ok=True)
    if agent_loaded():
        run(["/bin/launchctl", "bootout", DOMAIN + "/" + LABEL])
    atomic_write(AGENT, plistlib.dumps({
        "Label": LABEL, "ProgramArguments": ["/usr/bin/python3", str(SCRIPT), "forny", "--automatisk"],
        "RunAtLoad": True, "StartInterval": 21600,
    }))
    run(["/bin/launchctl", "enable", DOMAIN + "/" + LABEL])
    run(["/bin/launchctl", "bootstrap", DOMAIN, str(AGENT)])
    if agent_loaded(SERVICE):
        run(["/bin/launchctl", "bootout", DOMAIN + "/" + SERVICE])
    atomic_write(SERVICE_AGENT, plistlib.dumps({
        "Label": SERVICE, "ProgramArguments": ["/usr/bin/python3", str(SCRIPT), "listen"],
        "KeepAlive": True, "ThrottleInterval": 15,
    }))
    run(["/bin/launchctl", "enable", DOMAIN + "/" + SERVICE])
    run(["/bin/launchctl", "bootstrap", DOMAIN, str(SERVICE_AGENT)])
    note("Automatisk sjekk er registrert ved innlogging og hver sjette time.")


class SigningRequest(socketserver.BaseRequestHandler):
    # Each connection authorizes one operation on the locally configured phone.
    def handle(self):
        self.request.settimeout(4)
        key = self.server.key
        challenge = secrets.token_bytes(32)
        try:
            self.request.sendall(challenge)
            with self.request.makefile("rb") as stream:
                request = stream.read(65)
            if len(request) != 65 or request[:1] not in (b"A", b"M", b"S", b"0", b"1", b"2", b"3", b"4", b"5"):
                return
            expected = hmac.digest(key, b"request" + challenge + request[:33], "sha256")
            if not hmac.compare_digest(request[33:], expected):
                return
            if request[:1].isdigit():
                requested = int(request[:1])
                if requested != renewal_days():
                    save(POLICY, {"days": requested})
            response = self.server.check(request[:1] == b"M", request[:1] == b"S")
            body = json.dumps(response).encode()
            tag = hmac.digest(key, b"response" + challenge + request[:33] + body, "sha256")
            self.request.sendall(tag + body)
        except OSError:
            return


class SigningServer(socketserver.TCPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()

    def __init__(self):
        self.key = pairing_key().encode()
        self.worker = None
        self.next_attempt = 0
        self.next_manual = 0
        super().__init__(("::", 0), SigningRequest)

    def check(self, manual, status_only=False):
        state = load(STATE)
        now = time.time()
        running = self.worker is not None and self.worker.poll() is None
        # The six-hour launch agent may own the job independently of this server.
        with (STATE.parent / "jobb.lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                running = True
        days = renewal_days()
        due = days > 0 and state["expires"] <= now + days * DAY
        ready_at = self.next_manual if manual else self.next_attempt
        if not status_only and not running and (manual or due) and now >= ready_at:
            args = ["/usr/bin/python3", str(SCRIPT), "forny", "--force" if manual else "--automatisk"]
            self.worker = subprocess.Popen(args)
            if manual:
                self.next_manual = now + 60
            self.next_attempt = now + 900
            running = True
        attempt = load(RESULT)
        result = attempt.get("result", "")
        if result in ("building", "installing") and not running:
            result = "interrupted"
        retry = self.next_manual if manual and not running and now < self.next_manual else None
        return {"retryAt": retry, "attemptAt": attempt.get("at"), "days": days, "lastAutomatic": state.get("last_automatic"),
                "installed": state["installed"], "expires": state["expires"],
                "running": running, "result": result}


def listen():
    with SigningServer() as server:
        name = "P45-" + hashlib.sha256(server.key).hexdigest()[:16]
        with subprocess.Popen(["/usr/bin/dns-sd", "-R", name, "_p45renew._tcp", "local.",
                               str(server.server_address[1])], stdout=subprocess.DEVNULL) as registration:
            server.timeout = 2
            try:
                while registration.poll() is None:
                    server.handle_request()
            finally:
                registration.terminate()


def status():
    print("Bonjour helper:", "loaded" if agent_loaded(SERVICE) else "offline")
    print("Automatisk jobb er " + ("lastet." if agent_loaded() else "ikke lastet."))
    old = load(STATE)
    if old:
        print("Siste bekreftede installasjon fra skriptet:", stamp(old["installed"]))
        print("Tidligste profilutløp i denne installasjonen:", stamp(old["expires"]))
        renewed = old.get("last_automatic")
        print("Siste bekreftede automatiske fornyelse:", stamp(renewed) if renewed else "Ingen registrert ennå")
    if LOG.exists():
        print("\nSiste logglinjer:")
        print("\n".join(LOG.read_text().splitlines()[-8:]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("handling", choices=["oppdater", "oppsett", "status", "forny", "stopp", "listen"])
    parser.add_argument("prosjektmappe", nargs="?", type=Path)
    parser.add_argument("--automatisk", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--force", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Dette skriptet kjøres på Macen med Xcode installert.")
    os.umask(0o077)
    BASE.mkdir(parents=True, exist_ok=True)
    if args.handling == "listen":
        listen()
        return
    if args.handling == "status":
        status()
        return
    with (BASE / "jobb.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if args.handling == "forny":
                return
            raise RuntimeError("En signeringsjobb kjører allerede.")
        restore_profiles()  # Recover after a killed build or a power loss.
        if args.handling == "oppdater":
            if not SCRIPT.is_file() or not CONFIG.is_file() or not PAIRING.is_file():
                raise RuntimeError("Fant ikke eksisterende P45-oppsett.")
            atomic_write(BASE / "p45_signering.previous.py", SCRIPT.read_bytes())
            atomic_write(SCRIPT, Path(__file__).read_bytes())
            note("Mac-hjelperen er oppdatert. Trykk Forny nå i P45.")
            return
        if args.handling == "oppsett":
            setup(args.prosjektmappe)
        elif args.handling == "stopp":
            if agent_loaded(SERVICE):
                run(["/bin/launchctl", "bootout", DOMAIN + "/" + SERVICE])
            if SERVICE_AGENT.exists():
                SERVICE_AGENT.unlink()
            if agent_loaded():
                run(["/bin/launchctl", "bootout", DOMAIN + "/" + LABEL])
            if AGENT.exists():
                AGENT.unlink()
            note("Automatisk signering er stoppet.")
        else:
            config = load(CONFIG)
            if not config:
                raise RuntimeError("Kjør oppsett først.")
            before = load(STATE)
            try:
                install(config, automatic=args.automatisk, force=args.force)
            except Exception:
                record_result("failed")
                raise
            if load(STATE) != before:
                record_result("installed")
            elif args.force or (renewal_days() and before.get("expires", 0) <= time.time() + renewal_days() * DAY):
                record_result("unchanged")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, KeyError, plistlib.InvalidFileException, EOFError) as error:
        if BASE.is_dir():
            note(str(error))
        else:
            print(error, file=sys.stderr)
        sys.exit(1)
