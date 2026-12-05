# Developer convenience targets for charts/.
#
# All targets assume `make` is invoked with this Makefile's directory as the
# working directory. Both `cd charts && make lint` and
# `make -C charts lint` (from the repo root) work.

CHARTS   := upcloud-ccm upcloud-csi cloudflare-operator digitalocean-ccm digitalocean-csi psono hermes-agent claude-code-openai-wrapper isms-builder
CHARTS   += ankra-cloud-csi
CHARTS   += ankra-cloud-cosi
HELM     ?= helm
KCONFORM ?= kubeconform
CHARTS   += ankra-cloud-ccm
CHARTS   += gateway-api-crds
CHARTS   += kamaji
CHARTS   += cosi-controller

.PHONY: help lint template unittest test secret-scan version-check \
        sync sync-ccm sync-csi sync-cloudflare sync-do-ccm sync-do-csi check docs \
        hermes-digest hermes-digest-latest claude-wrapper-digest claude-wrapper-digest-latest \
        isms-builder-digest isms-builder-digest-latest

help:
	@printf 'Available targets:\n'
	@awk '/^[a-zA-Z][a-zA-Z0-9_-]*:/ {print "  " $$0}' $(MAKEFILE_LIST) | sort -u

lint:
	@echo "==> helm lint ankra-cloud-ccm"
	@$(HELM) lint --strict ankra-cloud-ccm \
		--set api.existingSecret=ci-placeholder
	@echo "==> helm lint upcloud-ccm"
	@$(HELM) lint upcloud-ccm \
		--set ccmConfig.clusterID=ci-test \
		--set credentials.username=ci --set credentials.password=ci
	@echo "==> helm lint upcloud-csi"
	@$(HELM) lint upcloud-csi
	@echo "==> helm lint gateway-api-crds"
	@$(HELM) lint --strict gateway-api-crds
	@echo "==> helm lint kamaji"
	@$(HELM) lint --strict kamaji
	@echo "==> helm lint cosi-controller"
	@$(HELM) lint --strict cosi-controller
	@echo "==> helm lint cloudflare-operator"
	@$(HELM) lint cloudflare-operator
	@echo "==> helm lint digitalocean-ccm"
	@$(HELM) lint digitalocean-ccm \
		--set credentials.token=ci
	@echo "==> helm lint digitalocean-csi"
	@$(HELM) lint digitalocean-csi \
		--set credentials.token=ci
	@echo "==> helm lint psono"
	@$(HELM) lint psono \
		--set base_url=https://psono.example.com \
		--set domain=example.com
	@echo "==> helm lint hermes-agent"
	@$(HELM) lint --strict hermes-agent
	@echo "==> helm lint claude-code-openai-wrapper"
	@$(HELM) lint --strict claude-code-openai-wrapper \
		--set secrets.existingSecret=ci-placeholder
	@echo "==> helm lint isms-builder"
	@$(HELM) lint --strict isms-builder \
		--set secrets.existingSecret=ci-placeholder
	@echo "==> helm lint ankra-cloud-csi"
	@$(HELM) lint --strict ankra-cloud-csi \
		--set api.existingSecret=ci-placeholder
	@echo "==> helm lint ankra-cloud-cosi"
	@$(HELM) lint --strict ankra-cloud-cosi \
		--set api.existingSecret=ci-placeholder

template:
	@mkdir -p /tmp/rendered
	@$(HELM) template ankra-cloud-ccm ankra-cloud-ccm \
		--namespace kube-system \
		--set api.existingSecret=ankra-cloud-ccm \
		> /tmp/rendered/ankra-cloud-ccm.yaml
	@$(HELM) template ccm upcloud-ccm \
		--set ccmConfig.clusterID=ci-test \
		--set credentials.username=ci --set credentials.password=ci \
		> /tmp/rendered/upcloud-ccm.yaml
	@$(HELM) template csi upcloud-csi --kube-version 1.34.0 > /tmp/rendered/upcloud-csi.yaml
	@$(HELM) template gateway-api-crds gateway-api-crds --kube-version 1.31.0 > /tmp/rendered/gateway-api-crds.yaml
	@$(HELM) template kamaji kamaji --namespace kamaji-system > /tmp/rendered/kamaji.yaml
	@$(HELM) template cosi-controller cosi-controller --namespace container-object-storage-system \
		> /tmp/rendered/cosi-controller.yaml
	@$(HELM) template cf  cloudflare-operator \
		--namespace cloudflare-operator-system \
		> /tmp/rendered/cloudflare-operator.yaml
	@$(HELM) template do-ccm digitalocean-ccm \
		--set credentials.token=ci \
		> /tmp/rendered/digitalocean-ccm.yaml
	@$(HELM) template do-csi digitalocean-csi --kube-version 1.34.0 \
		--set credentials.token=ci \
		> /tmp/rendered/digitalocean-csi.yaml
	@$(HELM) template psono psono \
		--namespace psono \
		--set base_url=https://psono.example.com \
		--set domain=example.com \
		--set ingress.enabled=true \
		--set adminClient.enabled=true \
		> /tmp/rendered/psono.yaml
	@$(HELM) template hermes hermes-agent \
		--namespace hermes \
		--set secrets.existingSecret=hermes-credentials \
		> /tmp/rendered/hermes-agent.yaml
	@$(HELM) template claude-wrapper claude-code-openai-wrapper \
		--namespace claude \
		--set secrets.existingSecret=claude-credentials \
		> /tmp/rendered/claude-code-openai-wrapper.yaml
	@$(HELM) template isms isms-builder \
		--namespace isms \
		--set secrets.existingSecret=isms-credentials \
		> /tmp/rendered/isms-builder.yaml
	@$(HELM) template ankra-cloud-csi ankra-cloud-csi --kube-version 1.34.0 \
		--namespace kube-system \
		--set api.existingSecret=ankra-cloud-csi-api \
		> /tmp/rendered/ankra-cloud-csi.yaml
	@$(HELM) template ankra-cloud-cosi ankra-cloud-cosi \
		--namespace kube-system \
		--set api.existingSecret=ankra-cloud-csi-api \
		> /tmp/rendered/ankra-cloud-cosi.yaml
	@echo "rendered to /tmp/rendered/{upcloud-ccm,upcloud-csi,cloudflare-operator,digitalocean-ccm,digitalocean-csi,psono,hermes-agent,claude-code-openai-wrapper,isms-builder}.yaml"

unittest:
	@for c in $(CHARTS); do \
		if [ -d "$$c/tests" ]; then \
			echo "==> helm unittest $$c"; \
			$(HELM) unittest $$c; \
		else \
			echo "==> skipping $$c (no tests/ directory)"; \
		fi; \
	done

test: lint template unittest

secret-scan:
	@command -v gitleaks >/dev/null 2>&1 || { echo "install gitleaks: https://github.com/gitleaks/gitleaks#installing"; exit 1; }
	@echo "==> gitleaks dir (working tree — tracked, staged & untracked)"
	@gitleaks dir . --redact --verbose --no-banner
	@echo "==> gitleaks git (full history — same as CI)"
	@gitleaks git . --redact --no-banner

sync:
	@./scripts/sync-upstream.sh ccm
	@./scripts/sync-upstream.sh csi
	@./scripts/sync-upstream.sh cloudflare
	@./scripts/sync-upstream.sh do-ccm
	@./scripts/sync-upstream.sh do-csi

sync-ccm:
	@./scripts/sync-upstream.sh ccm $(VERSION)

sync-csi:
	@./scripts/sync-upstream.sh csi $(VERSION)

sync-cloudflare:
	@./scripts/sync-upstream.sh cloudflare $(VERSION)

sync-do-ccm:
	@./scripts/sync-upstream.sh do-ccm $(VERSION)

sync-do-csi:
	@./scripts/sync-upstream.sh do-csi $(VERSION)

check:
	@./scripts/sync-upstream.sh check
	@./scripts/sync-image-digest.sh hermes-agent check
	@./scripts/sync-image-digest.sh claude-code-openai-wrapper check
	@./scripts/sync-image-digest.sh isms-builder check

# Re-resolve the digest hermes-agent pins for its current tag.
hermes-digest:
	@./scripts/sync-image-digest.sh hermes-agent

# Move hermes-agent to the newest upstream tag and re-pin the digest.
hermes-digest-latest:
	@./scripts/sync-image-digest.sh hermes-agent latest

# Re-resolve the digest claude-code-openai-wrapper pins for its current tag.
claude-wrapper-digest:
	@./scripts/sync-image-digest.sh claude-code-openai-wrapper

# Move claude-code-openai-wrapper to the newest published image tag and re-pin.
claude-wrapper-digest-latest:
	@./scripts/sync-image-digest.sh claude-code-openai-wrapper latest

# Re-resolve the digest isms-builder pins for its current tag.
isms-builder-digest:
	@./scripts/sync-image-digest.sh isms-builder

# Move isms-builder to the newest upstream image tag and re-pin the digest.
isms-builder-digest-latest:
	@./scripts/sync-image-digest.sh isms-builder latest

# Every chart changed since origin/main has a higher version: than main's
# (the pull request gate in .ankra/pipeline.yaml; published versions are immutable).
version-check:
	@git fetch --quiet origin main
	@bash ci/version-bump-check.sh origin/main

docs:
	@command -v helm-docs >/dev/null 2>&1 || { echo "install helm-docs: https://github.com/norwoodj/helm-docs"; exit 1; }
	@helm-docs --chart-search-root=.
