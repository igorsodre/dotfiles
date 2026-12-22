# Notes

Commands that are useful now and then, kept out of `.zshrc`.

## Is nested virtualization on?

```bash
kvm-nested
```

It prints `1` or `Y` when it is on (AMD or Intel). To turn it on for AMD:

```bash
echo 'options kvm_amd nested=1' | sudo tee /etc/modprobe.d/kvm-nested.conf
```

Use `kvm_intel` on Intel. It takes effect after a reboot.

## Disk speed

List the disks, then measure cached and direct reads of one of them:

```bash
lsblk
sudo hdparm -Tt /dev/nvme0n1
```

## Search text, skipping a folder

```bash
grep -r "text" . --exclude-dir=node_modules
```

## Konsole: Shift+Return in Claude Code and other terminal apps

Konsole's default key table sends `\EOM` for Shift+Return. To send the sequence below instead:

1. Settings > Edit Current Profile > Keyboard > Edit.
2. Add a key binding: key `Return+Shift`, output `\r\E[H\E\x7fa`.
3. Click OK.
