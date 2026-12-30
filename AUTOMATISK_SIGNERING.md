# Automatic signing on a Mac

1. Keep the extracted project in a permanent local folder such as ~/Developer/P45. In Xcode select automatic signing and the same personal team for OpenBlue and P45Widgets. Preserve your existing bundle identifier when updating.
2. Connect the unlocked iPhone with USB. Use **P45-signering → Sett opp P45.command** from this release, choose the project folder and select the phone. The setup installs the app and two login agents. Running setup again replaces the previous jobs.
3. Allow local network access on the iPhone and incoming connections for the helper on the Mac if prompted. In **Settings → Signing**, check the expiry and Mac connection. **Renew now** requests an immediate signing attempt. Installation may close the app.
4. Disconnect USB and verify that the phone remains available in Xcode → Window → Devices and Simulators. The helper can receive requests over Wi-Fi even when Xcode requires USB for installation.

P45 checks on each foreground entry. The paired Mac attempts renewal starting three days before expiry by default. In Settings → Signing, change the lead time or disable automatic renewal. Changes take effect on the Mac after a successful connection. Enable notifications to get a reminder one day before expiry. A six-hour timer also runs while logged in. The Mac needs an active user session and access to the phone, Apple signing services and the project. Xcode may reuse an existing profile. A later expiry confirms successful renewal. If P45 has expired, connect the phone and run setup again.

The setup creates a local pairing key in ~/Library/Application Support/P45-signering/pairing.xcconfig and embeds it in the local app build. Keep the key and paired build private. Share the source project. Building directly in Xcode without this configuration disables phone-triggered signing until you run setup again. The helper advertises a Bonjour service and authenticates requests with a one-time challenge. It only runs the configured signing job. No Hyundai account or vehicle data is exchanged.

Open **Vis signeringsstatus.command** for logs. To unload both jobs use Terminal:

```bash
/usr/bin/python3 "$HOME/Library/Application Support/P45-signering/p45_signering.py" stopp
```

P45 0.15.1 shows the build and installation stages, the time of the last completed attempt and the resulting expiry. If Xcode returns the same or an earlier expiry, the helper keeps the existing installation. A cooldown message means no new job started. A missing reply means the result is unknown. Update the Mac helper together with the app for live progress.

**Renew now** works even outside the automatic renewal window. Each manual or scheduled renewal attempt uses a fresh build directory. An automatic check cannot block a subsequent manual attempt once the job has completed. Repeated manual requests have a 60-second cooldown. Xcode still controls provisioning and may reuse a valid profile. Renewal only installs a build when the earlier of the app and widget expiry dates moves forward.

### Update the Mac helper for P45 0.15.1

Run **Oppdater Mac-hjelper.command** once on the paired Mac. This replaces the helper used by the next signing job and saves a copy of the previous script. No new phone installation or pairing is required to enable the change.

For both manual and automatic renewal the helper follows [Apple’s guidance for requesting a new profile](https://developer.apple.com/help/account/provisioning-profiles/edit-download-or-delete-profiles/). During the Xcode build it temporarily sets aside cached development profiles matching the configured team, device and exact app or widget ID. Wildcards and unrelated profiles stay in place. Backups are restored after the build or on the next job after an interruption. New downloads take precedence if filenames collide. The log shows how many cached profiles were matched. Apple may still return the same expiry. Scheduled checks leave profiles untouched when automatic renewal is disabled or the renewal window has not started.
