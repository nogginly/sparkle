PONYC_DIR := vendor/ponyc
PONYC_VERSION = $(shell cat $(PONYC_DIR)/VERSION)
HOST_OS ?= $(shell uname -s)
HOST_ARCH ?= $(shell uname -m)
PONYC_DISTRO ?= $(shell if [ -r /etc/os-release ]; then . /etc/os-release && echo $$ID$$VERSION_ID; fi)
PONYC_ARCH = $(strip $(if $(filter x86_64 amd64,$(HOST_ARCH)),x86-64,$(if $(filter arm64 aarch64,$(HOST_ARCH)),arm64)))
PONYC_PLATFORM = $(strip $(if $(filter Darwin,$(HOST_OS)),apple-darwin,$(if $(filter Linux,$(HOST_OS)),$(if $(PONYC_DISTRO),unknown-linux-$(PONYC_DISTRO)))))
PONYC_URL = https://dl.cloudsmith.io/public/ponylang/releases/raw/versions/$(PONYC_VERSION)/ponyc-$(PONYC_ARCH)-$(PONYC_PLATFORM).tar.gz
TOOLS_PONYC ?= .tools/ponyc
PREFIX ?= $(HOME)/.local/sparkle
SPARKLE_VERSION = $(shell sed -n 's/^version: *//p' shard.yml)

.PHONY: ponyc ponyc-source ponyc-source-install ameba build test lint hunt certify install uninstall clean distclean

build:
	@mkdir -p bin
	crystal build src/sparkle.cr -o bin/sparkle

# Each spec file runs in its own process: the compiler linked into the
# specs keeps what each build allocates, and one process for the whole
# suite outgrows a 16 GB runner. Some specs run `bin/sparkle`, so it is
# built first.
# Built to `bin/spec`, as `crystal spec` uses one path for every run on the
# machine, and two at once can break each other.
SPECS = $(wildcard spec/*_spec.cr)

test: build
	@status=0; for f in $(SPECS); do echo "== $$f"; crystal build $$f -o bin/spec && bin/spec || status=1; done; exit $$status

lint:
	bin/ameba src spec

# Looks for false proofs in COUNT random programs, from seed SEED on.
SEED ?= $(shell date +%s)
COUNT ?= 20

hunt: build
	@crystal build script/hunt.cr -o bin/hunt
	bin/hunt bin/sparkle .hunt $(SEED) $(COUNT)

certify: build
	sh script/certify.sh .certify

ameba:
	@if ! shards check >/dev/null 2>&1 || [ ! -x bin/ameba ]; then \
		shards install && mkdir -p bin && cp lib/ameba/bin/ameba.cr bin && crystal build -o bin/ameba bin/ameba.cr; \
	else \
		echo "ameba is up to date"; \
	fi

install: build
	@SPARKLE_VERSION=$(SPARKLE_VERSION) PONYC_VERSION=$(PONYC_VERSION) sh script/install.sh install "$(PREFIX)" "$(TOOLS_PONYC)"

uninstall:
	@sh script/install.sh uninstall "$(PREFIX)"

ponyc:
	@if [ -x $(TOOLS_PONYC)/bin/ponyc ] && [ "$$(cat $(TOOLS_PONYC)/VERSION-installed 2>/dev/null)" = "$(PONYC_VERSION)" ]; then \
		echo "ponyc $(PONYC_VERSION) already installed in $(TOOLS_PONYC)"; \
	elif [ -z "$(PONYC_ARCH)" ] || [ -z "$(PONYC_PLATFORM)" ]; then \
		echo "no prebuilt ponyc for $(HOST_OS) $(HOST_ARCH); run 'make ponyc-source'"; exit 1; \
	else \
		rm -rf $(TOOLS_PONYC) && mkdir -p $(TOOLS_PONYC) && \
		if curl -fsSL "$(PONYC_URL)" | tar -xz --strip-components=1 -C $(TOOLS_PONYC) && [ -x $(TOOLS_PONYC)/bin/ponyc ]; then \
			echo "$(PONYC_VERSION)" > $(TOOLS_PONYC)/VERSION-installed; \
			echo "installed ponyc $(PONYC_VERSION) in $(TOOLS_PONYC)"; \
		else \
			rm -rf $(TOOLS_PONYC); \
			echo "download of ponyc $(PONYC_VERSION) failed; run 'make ponyc-source'"; exit 1; \
		fi; \
	fi

ponyc-source:
	cd $(PONYC_DIR) && cmake -P lib/build-libs.cmake
	cd $(PONYC_DIR) && cmake --preset release
	cd $(PONYC_DIR) && cmake --build --preset release
	$(MAKE) ponyc-source-install

# Installs the ponyc that `ponyc-source` built into .tools/ponyc, laid out as
# the prebuilt release is, so that `make build` finds it. A build from a git
# checkout names its version directory with the commit, as 0.78.2-c7a0a0462.
ponyc-source-install:
	rm -rf $(TOOLS_PONYC) $(TOOLS_PONYC)-install
	cmake --install $(PONYC_DIR)/build/build_release --prefix $(CURDIR)/$(TOOLS_PONYC)-install
	mkdir -p $(TOOLS_PONYC)
	@set -- $(TOOLS_PONYC)-install/lib/pony/$(PONYC_VERSION)*/; \
	if [ $$# -ne 1 ] || [ ! -d "$$1" ]; then \
		echo "expected one ponyc $(PONYC_VERSION) in $(TOOLS_PONYC)-install/lib/pony, found: $$*"; exit 1; \
	fi; \
	cp -R "$$1". $(TOOLS_PONYC)/
	rm -rf $(TOOLS_PONYC)-install
	echo "$(PONYC_VERSION)" > $(TOOLS_PONYC)/VERSION-installed
	@echo "installed ponyc $(PONYC_VERSION), built from source, in $(TOOLS_PONYC)"

clean:
	rm -rf bin/sparkle bin/ponyc_shim.o .sparkle .certify

distclean: clean
	rm -rf bin .tools
