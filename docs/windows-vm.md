# Windows VM

## Creating the VM

The `packages` and `services` steps install QEMU, libvirt, virt-manager and swtpm (the TPM that Windows 11 needs), and
add you to the `libvirt` group. In virt-manager:

- Firmware: UEFI (OVMF). Add a TPM 2.0 device (emulated).
- CPU: 1 socket, 6 cores, 2 threads. Memory: 32768 MiB.
- Disk and network: VirtIO. Add a second CD-ROM with `virtio-win.iso` to load the disk driver during the Windows install.
- Video: QXL or VirtIO. After the install, run `virtio-win-guest-tools.exe` from the CD; it also installs the SPICE agent.

## Sharing a folder

`~/Shared` on this PC appears as a drive in the Windows VM. The share uses virtiofs, which needs no network and no
passwords. The settings live in the VM's libvirt definition and in Windows services, so the share comes back after the
host or the VM restarts.

### On the host

```bash
./setup.sh vm-share <vm name>
```

The VM names come from `virsh -c qemu:///system list --all`. The command:

- creates `~/Shared`;
- turns on shared memory for the VM (virtiofs needs it);
- adds a virtiofs device with the tag `Shared` that points at `~/Shared`.

Running it again changes nothing. Shut the VM down and start it again so it gets the new device; a restart from inside
Windows keeps the old devices.

### In Windows (once)

1. Download the virtio-win guest tools (0.1.302 or newer) from
   https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/ and run `virtio-win-guest-tools.exe`.
2. Download WinFsp (2.2 or newer) from https://winfsp.dev/rel/ and install it with the default options.
3. Open PowerShell as Administrator and run:

   ```powershell
   sc.exe config VirtioFsSvc start= auto
   sc.exe start VirtioFsSvc
   ```

4. The folder appears as drive Z: in File Explorer.

To pick the drive letter, set it before starting the service:

```powershell
New-Item -Path 'HKLM:\Software\VirtIO-FS' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\Software\VirtIO-FS' -Name MountPoint -Value 'S:'
Restart-Service VirtioFsSvc
```

### If the drive is missing after Windows starts

Windows "Fast startup" can resume the old session without the virtiofs service. Turn hibernation off, which also turns
Fast startup off:

```powershell
powercfg /h off
```

Then check that the service runs: `Get-Service VirtioFsSvc` shows `Running`.

### Known problems

The virtio-win documentation calls Windows virtiofs a "Tech Preview"
([Virtiofs: Shared file system](https://github.com/virtio-win/kvm-guest-drivers-windows/wiki/Virtiofs:-Shared-file-system)).
From that page:

- Shares are case-sensitive unless you set the `CaseInsensitive` registry value, which "may not work properly".
- Some WinFsp file-system tests fail and are skipped, for example setting the system attribute on a file.
- Its setup for more than one share uses WinFsp's launcher, with VirtioFsSvc stopped.

Reported elsewhere: kernel memory (pool tag `Mmdi`) grew until Windows ran out of memory
([WinFsp issue 534](https://github.com/winfsp/winfsp/issues/534), closed in 2023; the WinFsp maintainer said WinFsp is not the cause). Check the
[virtio-win issues](https://github.com/virtio-win/kvm-guest-drivers-windows/issues) for the current state.
