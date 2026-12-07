<p align="center">
  <img src="assets/Birthdays-And-Presents.png" alt="Birthdays and Presents icon" width="128">
</p>

# Birthdays and Presents

Birthday countdowns, present ideas and what you gave in past years.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Birthdays-And-Presents)

## ✨ Features

Birthdays and Presents is a PowerShell/WPF tool that remembers everyone's birthday, counts down the days and keeps your present ideas and past presents in one place, so you're never caught out and never give the same thing twice.

- **Pictures or initials**: each person shows their initials in a circle, or a photo (or any picture) you choose for them, cut to a square from the middle.
- **Birthday countdowns**: everyone's next birthday, how many days to go and how old they'll be (when you know the year they were born). A 29 February birthday falls on 28 February in other years.
- **Warnings in the app**: a banner lists the birthdays inside their warning time (14 days to start with) and says when there's no present yet, plus Christmas (30 days before) and any thank-yous still to send.
- **Soon badge**: a row gets a warning badge when that person's birthday or Christmas is two weeks or less away (the same warning time as the banner).
- **Cards too**: **Cards for** (Birthday, Christmas, Both or None, apart from presents) and **Just a card**; the warnings say when there's no card yet, until you press **Card got** for that birthday or Christmas.
- **Present ideas**: jot down an idea for anyone at any time, with a rough price, where to get it (a shop or a web link) and whether it's for the birthday or Christmas. **Got it** turns an idea into a present.
- **Presents year by year**: what you gave each person (and what they gave you, with a thank-you tick), for which occasion and year, what it cost and where it came from.
- **Spending**: this year's spend for each person against their usual spend, and a Spending window with everyone's totals for any year.
- **Christmas list**: every row says how Christmas is going for that person, and a Christmas tab with everyone you buy for, what you've got them so far and their ideas.
- **Tabs, find and groups**: Coming up, Everyone, By month and Christmas; find (with Clear) looks in names, likes, notes, ideas and presents; groups such as Family, Friends and Work.
- **Export**: the people or every present as a spreadsheet (CSV, Excel-safe), and a calendar file (.ics) of everyone's birthdays repeating every year for Outlook, Google Calendar or a phone.
- **Backups**: everything in one zip, and Restore puts one back (keeping a copy of what you had).
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About.

## 🖼️ Screenshots

![Birthdays and Presents main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Birthdays-and-Presents-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Birthdays and Presents.cmd** in the unzipped folder. It makes a **Birthdays and Presents** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Birthdays and Presents.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Birthdays and Presents v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Birthdays and Presents.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Birthdays and Presents (the shortcut, the Start menu, or **Birthdays and Presents.cmd**).
2. Press **Add person** (Ctrl+N): the name, a group, the day and month of the birthday and, if you know it, the year they were born. Under **Presents for**, choose whether you buy them a present for their **Birthday**, at **Christmas** or **Both**.
3. Pick someone to see their countdown. **Add idea...** whenever something comes to mind, and **Add present...** (or **Got it...** on an idea) once it's bought.
4. Keep an eye on the banner at the top: it lists what's coming up and who still needs a present.
5. **Spending...** shows the year's totals, **Export...** saves a spreadsheet or a calendar file, and **Backup...** now and then keeps a copy of everything.

## ⚙️ Configuration

**Where settings live:** everything Birthdays and Presents stores is in `%APPDATA%\Birthdays and Presents\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. Nothing is sent anywhere.

- `people.json`: the people, their ideas and their presents.
- `settings.json`: the warnings, Christmas on or off, the look and where the window was.
- `Pictures\`: the pictures you chose for people, as small squares.
- `Backups\`: what you had before a backup was put back.
- `Birthdays and Presents.log`: anything that went wrong.

**Settings** has how many days before a birthday to warn you, whether Christmas is on the list and how early to warn about it, and the look (Light, Dark or the same as Windows).

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
