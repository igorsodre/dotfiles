# Shares ~/Shared with a libvirt VM through virtiofs. The VM keeps the setting, so it survives restarts of the host and the VM.

SHARE_DIR="$HOME/Shared"
SHARE_TAG=Shared
LIBVIRT_URI="${LIBVIRT_URI:-qemu:///system}"

step_vm_share() {
	local vm="${VM_NAME:-}"
	[[ -n "$vm" ]] || { warn "usage: ./setup.sh vm-share <vm name>  (names: virsh -c $LIBVIRT_URI list --all)"; return 1; }
	has virsh && has virt-xml || { warn "virsh and virt-xml are missing (run the packages step)"; return 1; }
	has xmllint || { warn "xmllint is missing (libxml2-utils on Debian and Ubuntu, libxml2-tools on openSUSE)"; return 1; }
	if ! virsh -c "$LIBVIRT_URI" uri >/dev/null; then
		warn "cannot connect to $LIBVIRT_URI (after the services step, log out and back in for the libvirt group)"
		return 1
	fi
	virsh -c "$LIBVIRT_URI" dominfo "$vm" >/dev/null || { warn "no VM named $vm"; return 1; }
	run mkdir -p "$SHARE_DIR"
	local xml
	xml="$(virsh -c "$LIBVIRT_URI" dumpxml --inactive "$vm")"
	if vm_has "$xml" "/domain/memoryBacking/access[@mode='shared']"; then
		info "ok: $vm has shared memory"
	else
		run virt-xml --connect "$LIBVIRT_URI" "$vm" --edit --memorybacking source.type=memfd,access.mode=shared
	fi
	if vm_has "$xml" "/domain/devices/filesystem[driver/@type='virtiofs'][target/@dir='$SHARE_TAG']"; then
		info "ok: $vm shares $SHARE_DIR as $SHARE_TAG"
	else
		run virt-xml --connect "$LIBVIRT_URI" "$vm" --add-device --filesystem \
			"type=mount,accessmode=passthrough,driver.type=virtiofs,source.dir=$SHARE_DIR,target.dir=$SHARE_TAG"
	fi
	note_manual "In the Windows VM, install virtio-win guest tools and WinFsp, then start the VirtIO-FS service: see docs/windows-vm.md"
	note_reboot "the VM $vm (shut it down and start it again; a reboot from inside Windows keeps the old devices)"
}

vm_has() {
	local xml="$1" xpath="$2"
	[[ -n "$(printf '%s' "$xml" | xmllint --xpath "$xpath" - 2>/dev/null)" ]]
}
