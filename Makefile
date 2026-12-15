CLANG = xcrun --sdk macosx clang
FLAGS = -O2 -Wall -fobjc-arc -framework Foundation -framework IOKit

.PHONY: all test clean
all: build/mx-wheel

build:
	mkdir -p "$@"

build/mx-wheel: src/mx-wheel.m | build
	$(CLANG) $(FLAGS) "$<" -o "$@"

build/wheel-tests: tests/wheel-tests.m src/mx-wheel.m | build
	$(CLANG) $(FLAGS) "$<" -o "$@"

test: build/mx-wheel build/wheel-tests
	./build/wheel-tests
	/bin/bash tests/install-tests.sh

clean:
	rm -f build/mx-wheel build/wheel-tests
