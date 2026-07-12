.PHONY: all build run package clean

all: build

build:
	swift build

run:
	swift run

package:
	Scripts/package-app.sh

clean:
	rm -rf .build
