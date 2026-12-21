// Plasma desktop script: builds the bottom panel once and marks it, so later runs leave it alone.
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
	panel.addWidget("org.kde.plasma.systemtray");
	panel.addWidget("org.kde.plasma.digitalclock");
	panel.addWidget("org.kde.plasma.showdesktop");
	panel.writeConfig(MARK, "1");
	print("panel: created");
}
