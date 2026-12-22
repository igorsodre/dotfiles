// Plasma desktop script: replaces every panel with one bottom panel, once, and marks it so later runs leave it alone.
var MARK = "dotfilesLayout";
var existing = panels().filter(function (p) { return p.readConfig(MARK, "") === "1"; });
if (existing.length > 0) {
	print("panel: already set up");
} else {
	panels().forEach(function (p) { p.remove(); });
	var panel = new Panel("org.kde.panel");
	panel.location = "bottom";
	panel.height = 42;
	panel.floating = false;
	panel.hiding = "none";
	panel.opacity = "translucent";
	panel.addWidget("org.kde.plasma.kickoff");
	panel.addWidget("org.kde.plasma.pager");
	var tasks = panel.addWidget("org.kde.plasma.icontasks");
	tasks.currentConfigGroup = ["General"];
	tasks.writeConfig("groupingStrategy", 0);
	tasks.writeConfig("launchers", ["applications:systemsettings.desktop", "preferred://filemanager", "preferred://browser"]);
	panel.addWidget("org.kde.plasma.marginsseparator");
	// Klipper stays out of the tray because CopyQ handles the clipboard. Items not in knownItems are added back when enabled by default.
	var tray = panel.addWidget("org.kde.plasma.systemtray");
	tray.currentConfigGroup = ["General"];
	tray.writeConfig("knownItems", ["org.kde.plasma.notifications", "org.kde.plasma.volume", "org.kde.plasma.keyboardindicator", "org.kde.plasma.manage-inputmethod", "org.kde.plasma.networkmanagement", "org.kde.plasma.battery", "org.kde.plasma.mediacontroller", "org.kde.plasma.brightness", "org.kde.plasma.bluetooth", "org.kde.plasma.cameraindicator", "org.kde.plasma.clipboard", "org.kde.kdeconnect", "org.kde.plasma.devicenotifier", "org.kde.kscreen", "org.kde.plasma.keyboardlayout", "org.kde.plasma.printmanager", "org.kde.plasma.weather", "org.kde.plasma.dwellclicker"]);
	var extra = ["org.kde.plasma.notifications", "org.kde.plasma.volume", "org.kde.plasma.networkmanagement", "org.kde.plasma.mediacontroller", "org.kde.plasma.brightness", "org.kde.plasma.bluetooth", "org.kde.plasma.cameraindicator", "org.kde.plasma.devicenotifier", "org.kde.kscreen", "org.kde.plasma.keyboardindicator", "org.kde.plasma.weather", "org.kde.plasma.dwellclicker"];
	if (typeof HAS_BATTERY !== "undefined" && HAS_BATTERY) { extra.push("org.kde.plasma.battery"); }
	tray.writeConfig("extraItems", extra);
	tray.writeConfig("hiddenItems", ["CopyQ_copyq", "firewall-applet", "org.kde.plasma.keyboardindicator", "org.kde.plasma.mediacontroller"]);
	tray.writeConfig("shownItems", ["org.kde.plasma.networkmanagement", "org.kde.plasma.notifications"]);
	panel.addWidget("org.kde.plasma.digitalclock");
	panel.addWidget("org.kde.plasma.showdesktop");
	panel.writeConfig(MARK, "1");
	print("panel: created");
}
