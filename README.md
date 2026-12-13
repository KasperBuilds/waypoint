# Waypoint

Waypoint is a keyboard-first macOS launcher for finding files, folders, and apps. It requires macOS 14 or later and runs from the menu bar.

## Screenshots

Screenshots use sample files, processes, and speed readings.

![Waypoint search showing matching files and folders](docs/screenshots/search.png)

| Internet speed | Process finder |
| --- | --- |
| ![Download and upload dials with bandwidth history](docs/screenshots/speedtest.png) | ![Processes sorted by CPU with PID and memory usage](docs/screenshots/processes.png) |
| **Mini Calendar** | **World Clock** |
| ![Month grid with the selected date highlighted](docs/screenshots/calendar.png) | ![Current times in several saved cities](docs/screenshots/world-clock.png) |

![A multiword query ready to open in Google Chrome](docs/screenshots/chrome-search.png)

## Install

Download the Apple silicon build from [GitHub Releases](https://github.com/KasperBuilds/waypoint/releases), or build for your Mac with the macOS Command Line Tools:

```sh
./build.sh
open build/Waypoint.app
```

The downloadable build uses an ad hoc signature and has no Apple notarization. macOS may block it on first launch. Rebuilding can also require you to grant privacy permissions again.

| To | Shortcut |
| --- | --- |
| Show or hide Waypoint | Command–Space or the menu bar icon |
| Select a result | Up or Down |
| Open a result or run its default action | Return |
| Browse a selected folder | Option–Return |
| Reveal a result in Finder and reset to All search | Command–Return |
| Leave folder browsing | Escape |
| Preview a file | Command–Y |
| Open the selected result’s action menu | Command–K |
| Switch between Search, Saved, Clipboard, Snippets, and Workflows | Command–1 through Command–5 |

## Use Command–Space

Waypoint registers Command–Space when available. You can assign Option–Space to Alfred or another launcher.

1. If Alfred opens, go to **Alfred Preferences → General → Alfred Hotkey** and move it to another combination, such as **Option–Space**. [Alfred hotkey settings](https://www.alfredapp.com/help/general/)
2. If Spotlight opens, go to **System Settings → Keyboard → Keyboard Shortcuts → Spotlight** and change or turn off **Show Spotlight search**. Check **Input Sources** in Keyboard Shortcuts if the key still changes your input language. [Command–Space conflicts](https://www.alfredapp.com/help/troubleshooting/cmd-space/)
3. With Waypoint running, wait a few seconds and press **Command–Space**. The first item in Waypoint’s menu bar menu shows the available shortcut.

## Finding things

Type part of a name to find apps, folders, PDFs, HTML, and common documents such as Office files, CSVs, Markdown, and plain text. Choose **Files**, **Folders**, or **Apps** to narrow the results. Use **Any File** for source code, images, archives, and other file types. Browsing a folder directly shows all its regular entries. Multiple words must all match the name. Paste an absolute path or a path beginning with `~/` to jump directly to it. Use **Content** to find text in supported documents indexed by Spotlight. Waypoint searches a reusable, in-memory filename index alongside Spotlight. The index covers up to 250,000 entries, starts warming when Waypoint opens, and refreshes when reopened after a minute. Hidden entries, common build folders, and package contents are skipped by the fallback. Browse directly to reach a location outside that search.

Empty searches stay compact in every file scope. Chrome, Spotify, Terminal, Telegram, FaceTime, and Mail are ranked as defaults for short name prefixes such as `chr`, `spo`, `ter`, `tel`, `fac`, and `mai`. In **All** search, a two-word query with no local matches immediately offers Google in Chrome. Longer queries also offer Chrome, with exact local matches first. Press Return to open the selected result. Waypoint clears the query after successfully opening a result.

Waypoint learns from the apps you open through it. Recent and frequent launches move matching apps higher in search. If you type `s` and choose Spotify a few times, Waypoint learns to prioritize Spotify for `s`. This history stays on your Mac and ranking uses the last 28 days of launches.

The action menu lets you bookmark items, copy paths, and copy or move files and folders. Drag a result to Finder or an app that accepts files. You can also drop files from Finder into Waypoint and use the same actions. Copies and moves preserve existing items at the destination.

## Clipboard, snippets, and workflows

- Clipboard capture is opt-in. It keeps up to 80 text entries in memory, skips clipboard entries marked concealed or transient, and clears on quit. Review what you copy while history is enabled.
- Snippets are saved locally. Copy a snippet from the Snippets view and paste it into your app. Use `{date}` and `{clipboard}` to insert values when copying.
- Workflows run ordered steps that open local paths, open web URLs, or copy text. Create or edit them in the Workflows view.

## Full Disk Access

To let Waypoint search protected folders, add Waypoint.app under System Settings → Privacy & Security → Full Disk Access, enable it, and relaunch Waypoint. The filename index also scans iCloud Drive, shared folders, and browsable mounted volumes. The index is capped at 250,000 entries. You can browse an individual location directly by entering its path.

## Calculator

In **All** search, type an expression like `26 + 25`, `26/1.5`, or `(6 + 2)^2` to see the answer. Press Return to copy it.

## Spotify

In **All** search, type `sp` to show the compact Spotify player below the search bar. Press Return or Command–6 to search Spotify. Press Escape or Command–1 to return to file search.

With the Spotify desktop app running, click **Now Playing** and approve Spotify Automation access when macOS asks. Waypoint shows the cover, track, artist, and live playback progress with elapsed and total time. Use **Command–P** to pause or resume while Waypoint is in front. To change tracks, use the **Previous Track** and **Next Track** buttons or press Command–Left and Command–Right.

For results inside Waypoint, click the gear in the player to connect Spotify. Create a Spotify developer app, register `waypoint-spotify://callback` as its redirect URI, and enter its Client ID in Waypoint. Sign in through Spotify. The developer app owner needs Spotify Premium. Waypoint saves the Client ID locally and keeps the sign-in for the current Waypoint session.

Spotify search results show cover art when available. Click a track or select it and press Return to start playback and return to the compact player. Spotify sign-in asks for playback access so Waypoint can play on this Mac through Spotify Connect. macOS may ask you to allow Waypoint to control Spotify when using the desktop player.

## World Clock

Type `now` to see your local time alongside saved cities. Add or remove cities in **Time Zone Settings** in the launcher or its menu bar menu.

Type `1pm SGT 1am EST` to convert both times to your Mac’s current time zone. Each input uses today’s date in its source time zone. Results include the local date so you can see when a conversion crosses midnight. Press Return to copy the selected result. EST is fixed at UTC−5. Use ET or America/New_York for New York time with daylight saving.

## Kill Process

Type `kill` to list running apps and background processes. Add a name, path fragment, or PID to filter the list. Use the **Sort by** menu to switch between CPU and memory. The list refreshes while the launcher is open.

Press Return to request a quit, or Option–Return to force quit. Confirm the selected process before Waypoint sends the request. The actions menu also lets you copy the PID or executable path. Waypoint stops processes owned by the current user.

## Internet Speed Test

Type `speedtest` and press Return. The dials show activity on the primary network interface while the test runs and hold the final measured download and upload speeds afterward. Other traffic on the interface can affect the live readings. The built-in Apple test also measures idle latency and responsiveness under load. Press Command–L to switch between dials and detailed results. It runs only when requested. Use **Copy Results** for a text summary, or Command–R to rerun.

The **Run** menu also supports Ookla when its official CLI is installed in `/opt/homebrew/bin` or `/usr/local/bin`. Run the CLI in Terminal first to review Ookla’s terms. Its results can include jitter, packet loss, and a shareable result URL.

## Mini Camera and Mini Calendar

Type `cam` or select **Mini Camera** from the Waypoint menu. Press Return or click **Start Camera** to show a mirrored live preview. The camera stops when you hide Waypoint or leave the preview.

Type `cal` and press Return to open Apple Calendar. For Waypoint’s mini calendar, type `month` or `mcal`, or select **Mini Calendar** from the Waypoint menu. Use the arrows or Command–Left and Command–Right to browse months. The six-week calendar grid keeps the window the same size as you browse. Click **Today** to jump back, and press Return to copy the selected date. The month grid uses your Mac’s calendar and weekday preferences.
