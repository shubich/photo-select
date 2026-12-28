.PHONY: app icon

app:
	swift build
	mkdir -p ".build/PhotoSelect.app/Contents/MacOS" ".build/PhotoSelect.app/Contents/Resources"
	cp Info.plist ".build/PhotoSelect.app/Contents/Info.plist"
	cp Sources/PhotoSelect/Resources/PhotoSelect.icns ".build/PhotoSelect.app/Contents/Resources/PhotoSelect.icns"
	cp "$$(swift build --show-bin-path)/PhotoSelect" ".build/PhotoSelect.app/Contents/MacOS/PhotoSelect"
	codesign --force --sign - ".build/PhotoSelect.app"
	touch ".build/PhotoSelect.app"

icon:
	swift Assets/RenderAppIcon.swift ".build/PhotoSelect.iconset"
	mkdir -p Sources/PhotoSelect/Resources
	iconutil --convert icns ".build/PhotoSelect.iconset" --output Sources/PhotoSelect/Resources/PhotoSelect.icns
