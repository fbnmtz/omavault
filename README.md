# OmaVault

Manage local eCryptfs encrypted folders from the Omarchy bar. OmaVault provides a bar indicator, a vault dashboard, folder details, guided vault creation, and dependency settings. KeePassXC can supply a vault passphrase at mount time.

| Marketplace field | Value |
| --- | --- |
| Plugin ID | `omavault` |
| Version | `0.1.0` |
| Type | Omarchy shell bar widget |
| License | MIT (`LICENSE`) |
| Author | `fbnmtz` |
| Network access | None; no telemetry |

## Install

Install from the Omarchy plugin repository after it has been published. Replace the example URL with the repository URL shown by the Marketplace listing:

```bash
omarchy plugin add https://github.com/<owner>/omavault.git --enable
```

`omarchy plugin install` is an alias for `add`. The `--enable` option enables the widget after installation. To enable it later, choose a bar position if desired:

```bash
omarchy plugin enable omavault right
```

For a local checkout or development copy, place the plugin folder at `~/.config/omarchy/plugins/omavault`, validate it, then enable it:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/omavault
omarchy plugin enable omavault right
```

## Requirements

- Omarchy shell with support for third-party bar-widget plugins.
- `ecryptfs-utils`, providing the eCryptfs userspace tools used for mounting.
- eCryptfs kernel/filesystem support available on the running kernel.
- Python 3.
- KeePassXC and `keepassxc-cli` are optional; they are only needed for KeePassXC-assisted unlocks.

Open **Settings** in the plugin to check dependencies. The separate **Install** actions run the corresponding scripts in `scripts/` through an Omarchy terminal. **Inspect** displays each script before it is run. The eCryptfs installer uses `omarchy pkg add ecryptfs-utils` and attempts `sudo modprobe ecryptfs` if the module is not already available. The KeePassXC installer uses `omarchy pkg add keepassxc`. Package installation may request system authorization and depends on package/kernel availability for your system.

## Use

Click the OmaVault bar icon to open or close the dashboard. It shows managed vaults and their mounted state. From there, create a vault, mount or unmount it, open a mounted vault, or inspect its details. The Settings page also lets you browse for the encrypted source directory, mount directory, and optional KeePassXC `.kdbx` file.

When creating a vault, choose a name, an encrypted source directory, and a mount point. The plugin creates missing directories with owner-only permissions and stores vault metadata in `~/.config/omavault/vaults.json`. Keep the encrypted source empty for first use. eCryptfs initializes the encrypted view on its first successful mount. Back up the passphrase separately; losing it can make the encrypted files unrecoverable.

The first mount uses the eCryptfs passphrase. To use KeePassXC, first create a KeePassXC entry containing the same passphrase and associate its title/path with the vault. At unlock time the plugin asks for the database master password, retrieves the entry's `Password` field through `keepassxc-cli`, and passes the retrieved passphrase to the eCryptfs keyring setup for that mount. OmaVault does not create or modify KeePassXC entries. CLI unlock options can vary with KeePassXC versions and database configuration.

## Security and limitations

- Passphrases are not saved in OmaVault settings or logs. The KeePassXC master password is supplied to the CLI over standard input rather than as a command-line argument or environment variable. Retrieved secrets are held in process memory for the mount operation.
- Password fields are masked by default; the current UI does not provide a reveal control.
- Paths and names are passed to subprocesses as separate arguments; they are not evaluated as shell command strings.
- Removing a vault from OmaVault requires confirmation and removes only its management record. It does not delete the encrypted source or mount directory. Removing the plugin also leaves `~/.config/omavault` and vault data in place.
- eCryptfs is an older filesystem encryption system. It may be unavailable or unsupported with some kernels. The installer can install userspace tools and attempt to load an available module; it cannot add missing kernel support.
- Mount status is detected from the system mount table and refreshed when the dashboard opens or after plugin operations. Auto-unmount behavior is not currently implemented.
- KeePassXC entry selection is by configured entry title/path; the plugin does not write or synchronize database entries.
- This plugin does not provide a backup mechanism. Test recovery and maintain independent backups before storing important data.

## Update and remove

Update a Git-managed installation with:

```bash
omarchy plugin update omavault
```

Disable the widget but keep the plugin installed:

```bash
omarchy plugin disable omavault
```

Remove the installed plugin from Omarchy:

```bash
omarchy plugin remove omavault
```

Removing the plugin does not uninstall eCryptfs or KeePassXC and does not remove OmaVault's vault metadata, encrypted directories, or mounted files. Back up or remove those separately if that is what you intend.

## License

OmaVault is distributed under the MIT License. See [LICENSE](LICENSE).
