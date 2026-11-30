<div align="center">

<img src="docs/img/planifixator-demo.gif" alt="Coach, the Planifixator mascot, flexing in front of a dumbbell" width="220">

# Planifixator

**The Windows 11 timer that reminds you to move.**
Work sessions and movement breaks that follow each other on their own. Offline, no account, no administrator rights.

[![Download](https://img.shields.io/github/v/release/aziz-art/Planifixator?label=Download&style=for-the-badge)](https://github.com/aziz-art/Planifixator/releases/latest)
![Windows 11](https://img.shields.io/badge/Windows-11-0078D4?style=for-the-badge)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE?style=for-the-badge)

[Website](https://growdev.tn/en/planifixator/) · [Download](https://github.com/aziz-art/Planifixator/releases/latest) · [Report a problem or suggest an idea](https://github.com/aziz-art/Planifixator/issues/new/choose) · [Français](#français)

</div>

---

Hours go by sitting down, eyes on the screen. Planifixator lives in the notification area, keeps the time for you, and when a work session ends it shows a short reminder (with Coach, its mascot) telling you to stand up and move. Then the next session starts by itself.

## Why Planifixator

- **Nothing to sign up for.** No account, no connection, no data sent anywhere. Your settings and statistics stay in your own user folder.
- **Nothing to configure first.** Pick one of nine ready-made routines (Pomodoro, Deep Work, Study...) and go. Change the durations whenever you like.
- **Nothing heavy.** It runs on the Windows PowerShell and Windows Forms already included with Windows 11. It installs for your own Windows account, with no administrator rights.

## How it works

1. **Install it.** Unzip the download, then double-click `Install_Planifixator.bat`. Two questions: start with Windows? Desktop icon?
2. **Pick your rhythm.** Nine routines, from Pomodoro to Deep Work. By default: 50 minutes of work, 10 minutes of break.
3. **Work in peace.** Planifixator tucks itself into the notification area.
4. **Move at the right moment.** When the session ends, a reminder appears with a short message: stand up, stretch, rest your eyes, drink some water.

## A look at the settings

<table>
  <tr>
    <td width="50%"><img src="docs/img/settings-routine.webp" alt="Settings, Routine tab: the nine presets and the work, break and long-break durations"><br><sub><b>Routine</b>: nine presets and the durations</sub></td>
    <td width="50%"><img src="docs/img/settings-appearance.webp" alt="Settings, Appearance tab: five colour themes, three reminder layouts, four text sizes"><br><sub><b>Appearance</b>: colours, reminder layout, text size</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/img/settings-messages.webp" alt="Settings, Messages tab: the break heading and the rotating messages, one per line"><br><sub><b>Messages</b>: the break heading and the rotating messages</sub></td>
    <td width="50%"><img src="docs/img/settings-general.webp" alt="Settings, General tab: start with Windows, sound, seconds and other switches"><br><sub><b>General</b>: startup, sound, seconds</sub></td>
  </tr>
</table>

## Features

- Nine ready-made routines: Developer, Deep Work, Pomodoro, Study, Gaming, Office Work, Screen Care, Writing and Custom
- Adjustable focus, regular break and long break durations (the long break can be switched off)
- Three reminder layouts (a card over a full-screen backdrop, a large popup, or full screen) and an optional sound
- Five colour themes, four text sizes, editable heading and messages, optional background image
- Daily statistics: sessions, focus time and break time
- Tray menu (right-click the icon): open, pause or resume, take a break now, settings, exit
- Keyboard shortcuts in the main window: `Space` pause or resume, `B` break now, `S` settings
- Optional start with Windows
- Installs for the current Windows user, no administrator rights

### The nine routines

| Routine | Work | Break |
| --- | ---: | ---: |
| Developer | 50 min | 10 min |
| Deep Work | 90 min | 15 min |
| Pomodoro | 25 min | 5 min |
| Study | 45 min | 10 min |
| Gaming | 55 min | 5 min |
| Office Work | 50 min | 10 min |
| Screen Care | 40 min | 5 min |
| Writing | 45 min | 10 min |
| Custom | 50 min | 10 min |

## Install

1. Download `Planifixator_1_3_1_Windows11.zip` from the [latest release](https://github.com/aziz-art/Planifixator/releases/latest).
2. **Unzip the whole file** to a folder. Do not run the installer from inside the ZIP.
3. Double-click `Install_Planifixator.bat` and answer the two questions.

> **Windows may show "Windows protected your PC".** The installer is not digitally signed yet. Click **More info**, then **Run anyway**. The whole source is in this repository, so you can read it before you run it.

To uninstall, open **Settings > Apps > Installed apps**, select **Planifixator** and choose **Uninstall**. It asks before it deletes your settings and statistics.

<details>
<summary>Check your download (optional)</summary>

The SHA-256 of each ZIP is written in the release notes. To compare it with your file, run this in PowerShell:

```powershell
Get-FileHash .\Planifixator_1_3_1_Windows11.zip -Algorithm SHA256
```

</details>

## Requirements

- Windows 11
- Windows PowerShell 5.1 and Windows Forms (both included with Windows)

## Data and privacy

Planifixator has no account, no connection and no tracking. It stores its settings and daily statistics locally in `%APPDATA%\Planifixator`. The application files are installed in `%LOCALAPPDATA%\Planifixator\App`. Uninstalling leaves your settings and statistics in place unless you choose to delete them.

## FAQ

**Is my data sent anywhere?** No. There is no connection, no account and no tracking.

**Why does Windows show a warning?** The installer is not digitally signed yet. Click "More info", then "Run anyway".

**Is it a medical device?** No. It is a simple reminder. It does not replace the advice of a health professional.

**Is it available in French and Arabic?** The interface is in English for now. French and Arabic are planned. The installer already speaks English and French.

**Does it run on macOS or Linux?** No. Planifixator is built for Windows 11 only.

## Feedback

Something does not work, or you have an idea for a routine or a setting? [Open an issue](https://github.com/aziz-art/Planifixator/issues/new/choose). To hear about new versions, use **Watch > Custom > Releases** at the top of this page. If Planifixator is useful to you, a star helps other people find it.

## Made by GrowDev

Planifixator is a [GrowDev](https://growdev.tn) product, made in Tunisia. GrowDev also builds custom tools for teams: [websites and web apps, and automation of repetitive tasks](https://growdev.tn/en/planifixator/#sur-mesure).

## License

No license file is included yet. All rights remain with the author; please contact the author before reusing or redistributing the code.

---

## Français

**Planifixator** est un minuteur de concentration et de pauses mouvement pour **Windows 11**. Il alterne tout seul séances de travail et pauses, et vous rappelle de bouger au bon moment, avec Coach, sa mascotte.

- Hors ligne : ni compte, ni connexion, aucune donnée envoyée. Réglages et statistiques restent dans votre dossier utilisateur.
- Neuf routines prêtes à l'emploi (Pomodoro, Deep Work, Study...) aux durées réglables.
- Fonctionne avec le Windows PowerShell et Windows Forms déjà inclus dans Windows 11. Installation pour votre propre compte Windows, sans droits administrateur.

**Installation.** Téléchargez le ZIP depuis la [dernière version](https://github.com/aziz-art/Planifixator/releases/latest), **extrayez tout le fichier**, puis double-cliquez sur `Install_Planifixator.bat` (l'installateur parle français et anglais).

> **Windows peut afficher « Windows a protégé votre ordinateur ».** L'installateur n'est pas encore signé numériquement : cliquez sur **Informations complémentaires**, puis **Exécuter quand même**.

**À savoir.** L'interface de Planifixator est en anglais pour l'instant (français et arabe prévus). Pour Windows 11 uniquement. Ce n'est pas un dispositif médical : c'est un simple rappel.

Une idée, un problème ? [Ouvrez une issue](https://github.com/aziz-art/Planifixator/issues/new/choose). Plus d'informations : [growdev.tn](https://growdev.tn/planifixator/).
