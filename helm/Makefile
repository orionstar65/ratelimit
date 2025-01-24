SHELL := /bin/bash
REGISTRY ?= oci://us-docker.pkg.dev/operations-214718/pryon-helm-charts
subdirs ?= $(wildcard ./*/.)
CHARTS ?= $(patsubst %/.,%,$(subst ./,,$(subdirs)))
ver_targets := $(addprefix ver.,$(CHARTS))
build_targets := $(addprefix build.,$(CHARTS))
push_targets := $(addprefix push.,$(CHARTS))
# get_package_file generates the file path that helm will write to when it packages the chart.
define get_package_file
$(PACKAGES_DIR)/$(shell yq '.name + "----" + .version' $(1)/Chart.yaml).tgz
endef
.PHONY: helm-auth
helm-auth:
	gcloud auth application-default print-access-token | helm registry login -u oauth2accesstoken --password-stdin https://us-docker.pkg.dev
# Remove all ephemeral build files, including downloaded dependency charts and lock file
.PHONY: clean
clean:
	rm -rf ./*/charts/ ./*/tmpcharts*/
	rm -f ./*/Chart.lock ./*/Chart.yaml ./*/values.yaml
.PHONY: version
version: $(ver_targets)
.PHONY: build
build: $(build_targets)
.PHONY: push
push: $(push_targets)
# Calculate and set version in chart
# Example: make ver.pryon-client
version_chart := $(addprefix ver.,$(CHARTS))
.PHONY: $(version_chart)
$(version_chart): chart = $(subst ver.,,$@)
$(version_chart): CHART=$(chart)
$(version_chart):
	@echo "VERSION"
	@cp -f ./${CHART}/Chart_template.yaml ./${CHART}/Chart.yaml
	@SET_VERSION_QUIET=true source ../build-system/set-version.sh; VER_EXPR=".version=\"$${HELM_TAG}\""; yq -i $${VER_EXPR} ./${CHART}/Chart.yaml; echo "VERSION $(CHART) : $${HELM_TAG}"
	@cp -f ./${CHART}/values_template.yaml ./${CHART}/values.yaml
	@SET_VERSION_QUIET=true source ../build-system/set-version.sh; VER_EXPR=".image.tag=\"$${DOCKER_TAG}\""; yq -i $${VER_EXPR} ./${CHART}/values.yaml
	@echo "VERSION"
# Build the chart
# Pre-requisite: ver.pryon-client
# Example: make build.pryon-client
build_chart := $(addprefix build.,$(CHARTS))
.PHONY: $(build_chart)
$(build_chart): chart = $(subst build.,,$@)
$(build_chart): CHART=$(chart)
$(build_chart):
	@echo "BUILDING"
	@echo "BUILDING ${CHART}"
	@echo "BUILDING"
	@rm -rf ./${CHART}/charts/
	@rm -f ./${CHART}/Chart.lock
	# Add GODEBUG=http2client=0 to address the helm bug: https://github.com/helm/helm/issues/11415. Local issue: https://pryoninc.atlassian.net/browse/DEV-316
	@echo "Download all the dependent charts"
	@GODEBUG=http2client=0 helm dep build ./${CHART}
	@echo "Build chart"
	@GODEBUG=http2client=0 helm package -d ./${CHART}/charts/ ./${CHART}
	@echo "Lint chart"
	@GODEBUG=http2client=0 helm lint --quiet --with-subcharts ./${CHART}/charts/${CHART}*.tgz
# Push the chart to the registry
# Pre-requisite: ver.pryon-client build.pryon-client
# Example: make push.pryon-client
# NOTE: These only need to be pushed to the registry when merging to main.  Charts can be build and used locally for deployments
push_chart := $(addprefix push.,$(CHARTS))
.PHONY: $(push_chart)
$(push_chart): chart = $(subst push.,,$@)
$(push_chart): package_path = $(call get_package_file,$(chart))
$(push_chart): CHART=$(chart)
$(push_chart):
	@echo "PUSHING"
	@echo "PUSHING ${CHART} : $(subst /,,$(subst ----,-,$(package_path)))"
	@echo "PUSHING"
	@GODEBUG=http2client=0 helm push ./${CHART}/charts/$(subst /,,$(subst ----,-,$(package_path))) ${REGISTRY}