# Moving `bits` to the Framework Laptop 13 Pro

A walkthrough for swap day. The Framework takes over the old laptop's identity
(SSH host key, Tailscale node, login password, Wi-Fi networks), so the registry,
the secrets in `nix-vault` and the tailnet address `100.64.0.1` keep working
without a single change.

It is a clean install: **no files from the old home directory are copied.**
The home directory starts empty and Home Manager fills in the configuration.
Part 7 lists what that leaves behind.

Written 2026-12-02 against branch `bits-framework-13-pro` and run on the real
machine on 2026-12-04; what that run corrected is folded in. Where a step
depends on hardware, it says what to check and what to do if the check fails.

## How it works

The install is driven **from the old laptop** with
[nixos-anywhere](https://github.com/nix-community/nixos-anywhere). The old
laptop evaluates and builds the system (it can reach `nix-vault`; a fresh
installer cannot), partitions the Framework over SSH, copies the system across
and drops in the identity files. On the Framework you only boot a USB stick and
join Wi-Fi.

| Part | Where | Time |
|---|---|---|
| 0. Before the day | old laptop | 15 min |
| 1. Framework: firmware and installer | Framework | 10 min |
| 2. Pre-flight: check the hardware against the config | old laptop | 10 min |
| 3. Install | old laptop | 20–40 min |
| 4. Hand over and reboot | old laptop | 2 min |
| 5. First boot, Secure Boot, TPM unlock | Framework | 20 min |
| 6. Checks | Framework | 15 min |
| 7. Wrap up | either | 10 min |

Keep the old laptop untouched until part 6 passes. If anything goes wrong
before that, power the Framework off, run `sudo tailscale up` on the old laptop
and you are back where you started.

## What you need

- Both laptops on the **same network**, both on power.
- A USB stick with a current NixOS ISO. The graphical 26.11 one was used: a
  newer kernel than the minimal 26.05 image and NetworkManager for Wi-Fi.
- A new disk passphrase: long and random, stored in Bitwarden **before** you
  start. After part 5 it is only the recovery key.
- A PIN for the daily TPM unlock (digits or text, your choice).

---

## 0. Before the day (old laptop)

1. Check out the branch and make sure it builds. This also warms the store, so
   the install does not start with a long build:

   ```sh
   cd ~/nix-home
   git switch bits-framework-13-pro && git pull
   nix build --no-link .#nixosConfigurations.bits.config.system.build.toplevel
   ```

   A failure in `grug-far.nvim` is a flaky test: run the build again.

   **From here on, do not run `nixos-rebuild` on the old laptop.** On this
   branch `.#bits` is the Framework's configuration (Intel graphics, another
   disk layout, Secure Boot); switching the old machine to it would leave it
   unbootable.

2. Free space is not needed on the old laptop for the copy, but the build
   needs about 15 GB. `df -h /` should show that much.

3. Write the ISO to the USB stick (replace `sdX`; check with `lsblk`):

   ```sh
   ISO=nixos-graphical-26.11-x86_64-linux.iso
   sudo dd if=$ISO of=/dev/sdX bs=4M status=progress oflag=sync
   sudo cmp -n $(stat -c %s $ISO) $ISO /dev/sdX && echo STICK-OK
   ```

   Do not skip the `cmp`: a stick written on a flaky port booted into
   "emergency mode" (`failed to mount /sysroot/nix/.ro-store`) on swap day.

---

## 1. Framework: firmware and installer

1. Power on, press **F2** for the firmware setup.
2. **Administer Secure Boot** → turn **Enforce Secure Boot** off. The NixOS
   installer is not signed and will not boot otherwise. Do **not** use "Erase
   all Secure Boot Settings", now or later: that function is buggy on Framework
   firmware.
3. Save (F10), then boot the USB stick (**F12** for the boot menu).
4. In the installer, join Wi-Fi if you are not wired. Try `nmtui` first; if
   the ISO has no NetworkManager, use wpa_supplicant:

   ```sh
   sudo systemctl start wpa_supplicant
   wpa_cli
   > add_network
   > set_network 0 ssid "YOUR-SSID"
   > set_network 0 psk "YOUR-PASSWORD"
   > enable_network 0
   > quit
   ```

5. Give `root` a throwaway password and read the address:

   ```sh
   sudo passwd root
   ip -4 addr | grep inet
   ```

Leave the Framework at this prompt. Everything else until part 5 happens on the
old laptop. In the commands below, `FW` is the address you just read:

```sh
FW=192.168.x.y
```

---

## 2. Pre-flight (old laptop)

The branch contains guesses about hardware nobody had seen. Check them before
anything is erased.

```sh
ssh root@$FW 'lsblk -d -o NAME,SIZE,MODEL; echo; lsusb; echo; nixos-generate-config --no-filesystems --show-hardware-config | grep -A8 availableKernelModules'
```

| Check | Expected | If it differs |
|---|---|---|
| Disk name | `nvme0n1`, about 477 GiB | Change `device` in `hosts/bits/disko.nix` |
| `availableKernelModules` | Every module listed is also in `boot.initrd.availableKernelModules` in `hosts/bits/system.nix` (`nvme`, `xhci_pci`, `thunderbolt`, `usb_storage`, `sd_mod`) | Add the missing ones to `system.nix` |
| Fingerprint reader in `lsusb` | A Goodix device, vendor `27c6` | Note the id. Login works with the password regardless; see part 6 |

If you changed a file, commit it on the branch before going on (flakes only see
committed or staged files): `git commit -am "bits: hardware values from the machine"`.

---

## 3. Install (old laptop)

### 3a. Stage the identity

Everything the new machine inherits goes into one directory in RAM. It holds
private keys, so it is removed at the end of part 4.

```sh
STAGE=/dev/shm/fw-stage
mkdir -m 700 $STAGE && cd $STAGE
mkdir -p etc/ssh etc/NetworkManager var/lib

# SSH host keys: the host's identity, and what decrypts its sops secrets
sudo cp -a /etc/ssh/ssh_host_* etc/ssh/

# Accounts: your password, and the same user and group numbers as before
sudo cp -a /etc/passwd /etc/group /etc/shadow /etc/subuid /etc/subgid etc/
sudo cp -a /var/lib/nixos var/lib/

# Tailscale node, Wi-Fi networks, Bluetooth pairings, VPN profiles
sudo cp -a /var/lib/tailscale /var/lib/iwd /var/lib/bluetooth var/lib/
sudo cp -a /etc/NetworkManager/system-connections etc/NetworkManager/

# New Secure Boot keys for this machine
mkdir -p var/lib/sbctl
nix run nixpkgs#sbctl -- create-keys --disable-landlock \
  --database-path $STAGE/var/lib/sbctl/GUID --export $STAGE/var/lib/sbctl/keys

# nixos-anywhere reads the tree as you; on the Framework it all becomes root's
sudo chown -R $USER: $STAGE
```

### 3b. The disk passphrase

```sh
read -rs -p "Disk passphrase: " P && printf '%s' "$P" > /dev/shm/luks-passphrase && unset P
chmod 600 /dev/shm/luks-passphrase
```

### 3c. Run the install

This **erases the Framework's disk**. It formats, installs and then stops
without rebooting, so the old laptop can leave the tailnet first (part 4).

```sh
cd ~/nix-home
read -rs -p "Installer root password: " SSHPASS && export SSHPASS
nix run github:nix-community/nixos-anywhere -- \
  --flake .#bits \
  --env-password -i $HOME/.ssh/bits \
  --build-on local \
  --extra-files /dev/shm/fw-stage \
  --disk-encryption-keys /tmp/luks-passphrase /dev/shm/luks-passphrase \
  --phases kexec,disko,install \
  root@$FW
unset SSHPASS
```

It copies the `bits` SSH key to the installer first, so later commands need no
password. The `kexec` phase is skipped by itself because the target already
runs the NixOS installer. Expect about 11 GiB to be copied.

If it fails, nothing is lost: fix the cause and run the same command again. It
starts over from formatting.

---

## 4. Hand over and reboot (old laptop)

The system is installed but the Framework is still in the installer. Before it
boots for the first time:

```sh
# Take the old laptop off the tailnet BEFORE the Framework boots: two machines
# with the same node key knock each other offline.
# `down`, never `logout`: logout would deregister the node the Framework now owns.
sudo tailscale down

# Remove the staged secrets
rm -rf /dev/shm/fw-stage /dev/shm/luks-passphrase

# Reboot the Framework into the installed system
ssh root@$FW 'umount -R /mnt; reboot'
```

Pull the USB stick when the screen goes dark.

---

## 5. First boot, Secure Boot, TPM unlock (Framework)

1. **First boot.** Type the disk passphrase. Log in with your usual password
   (fingerprints are enrolled in part 6).

2. **Check the basics** before touching the firmware:

   ```sh
   tailscale status | head -3      # this machine as 100.64.0.1
   ls /run/secrets | head          # secrets decrypted
   sudo sbctl status               # sbctl is installed, with an owner GUID
   sudo sbctl verify               # all signed, except the `kernel-*` file
   ```

   Then get the repo; the home directory is empty and later steps use it. The
   GitHub key comes from the secrets, the `github.com-betongsuggan` host alias
   from Home Manager:

   ```sh
   git clone git@github.com-betongsuggan:Betongsuggan/nix-home.git ~/nix-home
   cd ~/nix-home && git switch bits-framework-13-pro
   ```

   `EFI/nixos/kernel-*.efi` showing as "not signed" is by design: the signed
   boot image carries the hashes of the kernel and the initrd and checks them.
   Never sign it by hand, the hash would no longer match. If any **other** file
   is unsigned, run `sudo nixos-rebuild switch --flake ~/nix-home#bits` and
   check again before going on.

3. **Put the firmware in Setup Mode.** Reboot, **F2**, **Administer Secure
   Boot**. For each of **PK Options**, **KEK Options** and **DB Options**:
   open it, choose **Delete**, select every entry and confirm "Delete this
   signature". Save with F10. (Again: not "Erase all Secure Boot Settings".)

4. **Enrol the keys.** Boot, log in:

   ```sh
   sudo sbctl enroll-keys --microsoft --firmware-builtin
   ```

   `--firmware-builtin` keeps Framework's own certificates, which its firmware
   updates need; `--microsoft` keeps the ones some device firmware is signed
   with.

5. **Enforce Secure Boot.** Reboot, **F2**, **Administer Secure Boot** →
   **Enforce Secure Boot** on, F10. After boot:

   ```sh
   bootctl status | grep "Secure Boot"   # enabled (user)
   ```

6. **TPM unlock with a PIN.** Only now, with Secure Boot enforced, because the
   TPM binds the key to this exact Secure Boot state:

   ```sh
   sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes \
     /dev/disk/by-partlabel/disk-main-luks
   sudo systemd-cryptenroll /dev/disk/by-partlabel/disk-main-luks   # lists a password and a tpm2 slot
   ```

   Reboot: it now asks for the PIN. The passphrase stays valid as the recovery
   key. If the TPM ever refuses (after a firmware update, or if the Secure Boot
   keys change), the passphrase prompt appears; then re-enrol with the same
   command plus `--wipe-slot=tpm2`.

---

## 6. Checks (Framework)

```sh
ssh controller true && echo ok              # SSH identity and tailnet
swapon --show                               # only /dev/dm-*, no zram
cat /sys/module/zswap/parameters/enabled    # Y
lsmod | grep -E "^xe|cros_ec|framework"     # GPU driver and the EC module
sudo framework_tool --versions              # talks to the embedded controller
systemctl status thermald fw-fanctrl --no-pager | grep -E "●|Active"
systemd-analyze                             # old laptop: 39.7 s
```

Then by hand:

- **Fingerprint:** `fprintd-enroll`, then lock the screen and unlock with it.
  If it reports no device, compare the `lsusb` id from part 2 with
  `my.fingerprint` in `system.nix`.
- **Suspend:** close the lid on battery, open it again.
- **Hibernate:** `systemctl hibernate`, power on, unlock, check your windows
  are back.
- **Display, keyboard backlight, touchpad, speakers, microphone, webcam,
  Bluetooth, an external monitor through USB-C.**
- **Firefox and Slack** start (fresh profiles: sign in again); **docker** runs
  a container.

Known possibilities, none of them blocking:

| Symptom | Meaning | Action |
|---|---|---|
| `fw-fanctrl` failed | Its EC tool does not know this board yet | Nothing; the firmware keeps its own fan curve. Remove `hardware.fw-fanctrl.enable` if the failed unit bothers you |
| `thermald` exits | Not expected (2.5.11 lists Panther Lake) | Note the log line for the card |
| `cros_ec` missing from `lsmod` | The community EC module does not bind | Charge limit through sysfs is unavailable; `framework_tool --charge-limit 80` still works |

Optional, once it all works:

```sh
fwupdmgr refresh && fwupdmgr get-updates && fwupdmgr update   # firmware
# the 80 % charge limit is declarative (my.power-management.chargeLimit, TLP)
nix path-info -Sh /run/current-system                          # closure size, for the SPEC
```

In the firmware, disable network (PXE) boot and unused boot devices so the
power-on self-test stays short.

---

## 7. Wrap up

1. Merge draft PR #3 (`bits-framework-13-pro`) on GitHub with a merge commit
   (it needs the Betongsuggan account, not the work one), then on the
   Framework:

   ```sh
   cd ~/nix-home && git switch main && git pull
   ```

   Merging brings the nixpkgs bump to **every** host; each one picks it up at
   its next rebuild. `desktop` and `island-stationary` lose the work cloud
   tooling (LocalStack, AWS CLI, Terraform) with it.

2. Write the measured values into `hosts/bits/SPEC.md`: closure size, boot
   time, fingerprint id, anything from the table in part 6.

3. Move Deck card #146 to Done.

4. **What the clean install left on the old laptop.** Nothing from
   `/home/birgerrydback` came along. Most of it is rebuilt by Nix or fetched
   again; these are the things that exist only there, so look through them
   before the wipe:

   | On the old laptop | How to get it back |
   |---|---|
   | Repositories in `~/Development`, `~/nix-home`, `~/nix-vault` | `git clone`. **Unpushed commits, stashes and uncommitted changes are lost**: check each with `git status` and `git stash list` |
   | Browser profiles (`~/.mozilla`, Chromium) | Sign in again; logins come from Bitwarden. Open tabs, history and extension settings are gone unless synced |
   | Slack, `gh`, AWS, Pulumi, Docker registry logins | Sign in again |
   | Claude Code state (`~/.claude`: settings, project memory) | Not recoverable; copy the directory by hand if you want it |
   | Docker volumes and local databases (`~/.local/share/docker`) | Recreate, or export the ones you need first |
   | `~/Documents`, `~/Downloads`, `~/Videos` (about 18 GB) | Only by copying |
   | `~/.ssh/id_ed25519_sk_bootstrap` (the YubiKey's SSH handle) | `ssh-keygen -K` with the YubiKey inserted writes it again |
   | `~/Games`, Steam (about 100 GB) | Steam is back (20d24bd), but downloads games again; Battle.net in `~/Games` stays off |

   The old laptop stays readable until you wipe it, so anything missed can
   still be fetched over the LAN or with a USB stick. It cannot come back onto
   the tailnet.

5. **Old laptop.** It must never run `tailscale up` again: its node key now
   belongs to the Framework. When you are sure nothing is missing (give it a
   week), wipe it:

   ```sh
   sudo cryptsetup erase /dev/nvme0n1p1    # destroys the LUKS header; the disk is unreadable after this
   ```

   `nvme0n1p1` is the encrypted partition on the old laptop today (`lsblk` shows it as `crypt`); run this from a USB stick, not from the running system.

---

## If something goes wrong

- **Before part 5:** power the Framework off, `sudo tailscale up` on the old
  laptop. Nothing has changed there.
- **The Framework does not boot after enabling Secure Boot:** F2, turn
  **Enforce Secure Boot** off, boot, run `sudo sbctl verify` and
  `sudo nixos-rebuild switch --flake ~/nix-home#bits`, then enable it again.
- **Wrong passphrase stored, or forgotten:** before part 5 step 6 there is no
  other way in; rerun part 3 (the disk is erased again). After it, the PIN and
  the passphrase are independent.
- **No login possible on first boot:** boot the USB stick again,
  `cryptsetup open /dev/disk/by-partlabel/disk-main-luks cryptroot`,
  `vgchange -ay`, `mount /dev/vg/root /mnt`, `nixos-enter`, `passwd birgerrydback`.
