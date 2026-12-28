.PHONY: app

app:
	swift build
	mkdir -p ".build/PhotoSelect.app/Contents/MacOS"
	cp Info.plist ".build/PhotoSelect.app/Contents/Info.plist"
	cp "$$(swift build --show-bin-path)/PhotoSelect" ".build/PhotoSelect.app/Contents/MacOS/PhotoSelect"
