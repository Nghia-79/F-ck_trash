# Year-End Disk Cleanup Toolkit (v2.1)

[Tiếng Việt](README.md) | **English**

A portable toolkit that runs directly on **Windows 10 / 11** (from a **USB drive** or **downloaded from GitHub**) with **no installation required**.  
Designed to **quickly scan drives `C:\` and `D:\`**, surface **large files, auto-generated junk, and stale unused folders**, and clearly label safety levels so users or technicians can review and clean disks safely.

---

## Key Features (v2.1)

- **Multi-threaded scanner for `C:\` and `D:\` (100% read-only):** never modifies or deletes any file during a scan.
- **Priority Section #1 — `Safe to Delete Now`:** isolates temporary files (`Temp`), crash dumps (`CrashDumps`/`CrashReports`/`WER`), regenerable app/browser caches, and Windows Update leftovers (`SoftwareDistribution\Download`, `Windows.old`) — **no impact on system functionality or logins, and zero personal user data**. *(`C:\$WinREAgent` is managed by Windows for WinRE updates and is not removed by Disk Cleanup, so it is kept as a separate Yellow note.)*
- **Interactive large-file filter (`≥ 100 MB`):** search by filename/extension (`.mp4`, `.zip`, `.iso`, `.tmp`, ...), filter by drive (**`C:` / `D:`**), risk level (**Green / Yellow / Red**), age (**`> 180 days`**), and copy paths with one click (automatically **Locked** for system/app paths).
- **Auto-generated junk / cache / dev-build detection (`≥ 50 MB`):** tracks bytes written in the **last 24 hours**, matches paths against **running processes**, and **deduplicates** parent/child entries (e.g. won't list both `Cache` and `Cache\Cache_Data`).
- **App & SDK installation protection:** automatically excludes / locks `AppData\Local\Programs\`, `WindowsApps\`, `\resources\app\node_modules`, and `flutter\bin\cache` in both the scan report and the `[8]` delete guardrail.
- **Stale folder detection (`≥ 180 days`, `≥ 100 MB`):** surfaces old VMs, installers, or unused projects on `D:\` and `C:\Users\...`.
- **Recycle Bin–first deletion:** option `[8]` supports both files and folders under `C:\Users\...` and `D:\`, recommending **`[R]` (recoverable via Recycle Bin)** over permanent deletion.
- **Before / After report for both `C:` and `D:`:** generates a visual HTML summary card and only attaches `clean_log` entries created **after the latest scan**.
- **Technician-friendly UX:** enlarged console font (`Consolas 22`), Vietnamese diacritics UI, `Copy` button fallback that works over `file://`, and `.bat` launchers that auto-verify/restore **UTF-8 BOM** before running.

---

## Project Structure

```text
don-rac-cuoi-nam/
├── 1_Scan_May.bat              # Step 1: Scan C & D (READ-ONLY, 100% safe)
├── 2_Clean_Tool.bat            # Step 2: Interactive cleanup checklist with confirmations
├── 3_Bao_Cao_Sau_Don.bat       # Step 3: Export Before / After summary (C & D)
├── scripts/
│   ├── scan.ps1                # Multi-threaded C# scanner + HTML, _ai.txt, baseline export
│   ├── clean.ps1               # Cleanup menu [1]–[8] with safety guardrails & logging
│   ├── after_report.ps1        # Before / After HTML report generator
│   └── console_ui.ps1          # Enlarges cmd console font for readability
├── reports/                    # Auto-created at runtime (ignored by .gitignore)
│   ├── <Machine>_<Date>_report.html
│   ├── <Machine>_<Date>_ai.txt
│   ├── <Machine>_latest_baseline.json
│   ├── <Machine>_clean_log_<Date>.txt
│   └── <Machine>_<Date>_ket_qua.html
├── .gitignore                  # Prevents committing personal scan reports to GitHub
├── README.md                   # Vietnamese documentation
└── README.en.md                # English documentation
```

---

## How to Run on a PC

### Option 1: Portable USB (recommended when offline)
Copy the entire `don-rac-cuoi-nam/` folder onto a USB drive, plug it into the target PC, and run directly.

### Option 2: Download from GitHub (no USB needed)
1. Open: https://github.com/Nghia-79/F-ck_trash
2. Click **`Code`** → **`Download ZIP`**.
3. **Extract the ZIP** to the Desktop or `D:\` *(do not run scripts directly from inside the archive)*.
4. If Windows SmartScreen shows *"Windows protected your PC"*: click **`More info`** → **`Run anyway`** *(or before extracting, right-click the `.zip` → `Properties` → check **`Unblock`** → `OK`)*.

---

## Standard 3-Step Workflow

### Step 1: Scan & Diagnose (`1_Scan_May.bat`)
1. Double-click **`1_Scan_May.bat`**.
2. Wait **20–60 seconds** (depending on the size of drives `C:` and `D:`).
3. Your browser automatically opens **`reports\<Machine>_<Date>_report.html`**.
   - **Section 1 (`Safe to Delete Now`):** handle these first — zero risk to system functionality or user data.
   - **Section 2 (`Large Files`):** search and filter together with the user.
   - **Sections 3–4:** inspect active cache/log writers and stale folders (`≥ 180 days`).
4. *(Optional)* Share **`reports\<Machine>_<Date>_ai.txt`** (which automatically masks personal filenames inside `Desktop / Documents / Pictures / Videos / Music`) with an AI assistant:
   > *"Analyze this disk scan report: group items into Green (safe to delete), Yellow (review or move to D:), Red (keep untouched), and recommend a cleanup order."*

**Color Legend:**
| Badge | Meaning |
| --- | --- |
| **Green (Safe)** | Temp files, crash dumps, regenerable caches, Windows Update leftovers |
| **Yellow (Review)** | Large files/folders (videos, archives, disk images, VMs, Zalo, CapCut, installers…) — **always ask the user** before deleting or moving |
| **Red / `Locked`** | System & app/SDK install paths (`Windows`, `Program Files`, `ProgramData`, `AppData\Local\Programs\`, `WindowsApps\`, `flutter\bin\cache`, `pagefile.sys`, `hiberfil.sys`, `System Volume Information`) — **Copy button disabled** |

---

### Step 2: Safe Checklist Cleanup (`2_Clean_Tool.bat`)
*(To disable Hibernate `[6]` or run WinSxS DISM cleanup `[4] → b`, **right-click `2_Clean_Tool.bat` → Run as administrator**.)*

| Option | Action | Safety Notes |
| --- | --- | --- |
| **`[1]`** | Clean `User Temp`, `Windows Temp`, `CrashDumps` | 100% safe; locked files in use are skipped automatically |
| **`[2]`** | Clean browser caches (Chrome, Edge, Cốc Cốc) | Close browsers first; also cleans **`Storage\ext`** extension caches; **keeps passwords & logins** |
| **`[3]`** | Empty Recycle Bin (C & D) | Run only after confirming nothing important is in the Recycle Bin |
| **`[4]`** | Disk Cleanup (`a`) / DISM WinSxS (`b` — Admin) | Cleans old Windows Update files, `Windows.old`, `Delivery Optimization` |
| **`[5]`** | Clean Dev / Creative caches (`npm`, `pip`, `Adobe`, `Gradle`) | `[5c]` only deletes `Media Cache`, `Media Cache Files` & `Peak Files` (preserves `.mogrt`/LUTs); `npm`/`pip`/`Gradle` re-download when needed |
| **`[6]`** | Disable / Enable Hibernate (`C:\hiberfil.sys`) | Requires Admin; frees 3–8 GB if Hibernate is unused |
| **`[7]`** | Move heavy dev data to `D:\` (`npm-cache`, Android AVD) | Checks `ReparsePoint` (avoids junction loops) and **warns if the destination folder already exists on `D:\`** (rename / merge / cancel); never deletes the original automatically |
| **`[8]`** | Delete a copied large file or junk folder | Allowed under `C:\Users\<User>\...` or `D:\...` (blocks `AppData\Local\Programs\`, `WindowsApps\`, `flutter\bin\cache`); choose **`R`** (send to Recycle Bin — **recommended**) or **`X`** (type **`XOA`** to delete permanently) |

> **Notes for Option `[8]`:**
> - Choosing **`[R]`** moves items to the Recycle Bin; free space only increases after running **`[3]` (Empty Recycle Bin)**.
> - The HTML report is a **static snapshot** taken at scan time — re-run `1_Scan_May.bat` to refresh the list.

#### Cleaning with Disk Cleanup (`[4] → a`)
1. Choose **`[4]` → `a`** *(or `Win + R` → `cleanmgr` → select `C:`)*.
2. Click **`Clean up system files`** *(shield icon at bottom-left)* → select **`C:`** again → **OK**.
3. Check the safe categories:
   - **Windows Update Cleanup** *(usually the largest)*
   - **Temporary Windows installation files / Previous Windows installation(s)** *(if present)*
   - **Temporary files**
   - **Delivery Optimization Files**
   - **Windows Error Reporting Files / DirectX Shader Cache**
4. **Uncheck `Downloads`** (to avoid deleting recent downloads), and only check `Recycle Bin` after verifying it.
5. Click **`OK`** → **`Delete Files`** and wait for completion (2–5 minutes if update leftovers are large).

---

### Step 3: Export Before / After Report (`3_Bao_Cao_Sau_Don.bat`)
1. Run **`3_Bao_Cao_Sau_Don.bat`** *(do not clear `reports\` beforehand — it reads `*_latest_baseline.json` and `*_clean_log_*.txt`)*.
2. Your browser opens **`reports\<Machine>_<Date>_ket_qua.html`**, showing:
   - Total **GB freed** across both **`C:`** and **`D:`**.
   - **Before / After** usage bars.
   - Operation log from the current session.
   - Maintenance tips to prevent disks from filling up again.

---

## Managing `reports/` & Privacy

- Files in `reports/` are only a few dozen KB each, but they may contain **machine names and local paths**.
- **After servicing another PC:** once you've shared `*_ket_qua.html`, **delete the files inside `reports\`** *(and remove the downloaded toolkit folder if you used GitHub ZIP)*.
- **When pushing to GitHub:** [`.gitignore`](.gitignore) automatically excludes everything inside `reports/`.

---

## Safety Guidelines

- **Transparency:** always review findings with the user before deleting Yellow items.
- **Never blindly delete app/personal data:** review `ZaloData`, `CapCut`, `Downloads`, family photos, and videos with the user or **move them to `D:\`**.
- **Be careful with `.git` folders:** do not delete individual `*.pack` files inside `.git\objects\pack\` of active repositories, or you can corrupt Git history.
- **Watch out for duplicate folders when moving `C:\` → `D:\`:** if a folder with the same name already exists on `D:\` (e.g. from a prior move using another tool/AI), option `[7b]` warns you and offers a new name (`D:\AndroidAVD_2`) instead of blindly overwriting. Avoid running `Move-Item` or `mklink` over an existing folder name.
- **Never manually delete system / app install directories:** `C:\Windows`, `Program Files`, `ProgramData`, `AppData\Local\Programs`, `flutter\bin\cache`, or the root `AppData` folder.
- **Close apps locking files first:** close browsers before running `[2]`, and close VMware/VirtualBox before removing a VM folder.
- **Small console text:** classic Command Prompt auto-scales to `Consolas 22`; in Windows Terminal, press **`Ctrl +`** or **`Ctrl + scroll`** to zoom.

---

## Updating GitHub

```powershell
git add .
git status   # Make sure no files from reports/ are staged
git commit -m "Describe changes"
git push
```
