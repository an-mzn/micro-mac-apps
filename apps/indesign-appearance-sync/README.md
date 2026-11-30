# Adobe Appearance Sync

Matches Adobe InDesign, Illustrator, and Photoshop interface brightness to the macOS appearance. An ExtendScript startup script loads a small native bundle into each app. The bundle listens for macOS appearance notifications, then briefly starts `osascript` to set that app's scripting preference. InDesign uses `app.generalPreferences.uiBrightnessPreference`; Illustrator uses `app.preferences.setRealPreference("uiBrightness", value)`; Photoshop uses its Action Manager interface preference. Photoshop switches between its light gray and dark gray themes. There is no polling, overlay, or always-running helper process. The bundle and observer remain in each app while it is open; resource use has not been benchmarked.

The sync changes interface brightness only. It does not change document colours, canvas colours, or other preferences. It does not change when you manually change an app's brightness until the next macOS appearance event or app launch. macOS may request Automation permission for each Adobe app. The preference calls use Adobe's scripting APIs, but startup script locations and behavior may vary between app versions.

## Install

Open the Adobe app or apps you want to sync, then run:

```sh
./build.sh
./install.py                 # install in Illustrator
./install.py indesign        # InDesign only
./install.py illustrator     # Illustrator only
./install.py photoshop       # Photoshop only
```

The bundle must remain at this project location. InDesign's startup script is installed in its user `Scripts/Startup Scripts` folder. Illustrator's script is installed in `~/Library/Application Support/Adobe/Startup Scripts CC/Illustrator`; Photoshop's is installed in `~/Library/Application Support/Adobe/Startup Scripts CC/Adobe Photoshop`. Moving this project requires reinstalling the scripts from its new location. Changes to compiled native code require restarting the Adobe app. Build with `CODESIGN_IDENTITY` set to a signing identity if desired; otherwise the bundle is ad-hoc signed.

## Disable

```sh
./install.py --uninstall                  # remove Illustrator
./install.py --uninstall indesign         # InDesign only
./install.py --uninstall illustrator      # Illustrator only
./install.py --uninstall photoshop       # Photoshop only
```

Uninstall removes only the managed startup script and stops the observer in an app that is currently open. The bundle may remain loaded until that app exits. It leaves the last selected brightness in place; change it in Adobe preferences if needed.
