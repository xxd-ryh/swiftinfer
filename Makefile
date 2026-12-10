.PHONY: build test run-release demo clean

build:
	swift build

test:
	swift test

run-release: build
	.build/debug/swiftinfer serve --engine mock

demo:
	swift run swiftinfer serve --engine mock

clean:
	swift package clean
	rm -rf .build
