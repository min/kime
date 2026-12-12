.PHONY: formatted format lint check-unsafe verify verify-pure bench

formatted:
	swiftlint --fix --quiet
	swiftformat .

format: formatted

lint:
	swiftformat --lint .
	swiftlint --strict --quiet
	KIME_STRICT=1 ./scripts/check-unsafe.sh

check-unsafe:
	KIME_STRICT=1 ./scripts/check-unsafe.sh

verify:
	KIME_STRICT=1 ./scripts/verify.sh all full

verify-pure:
	KIME_PURE=1 KIME_STRICT=1 ./scripts/verify.sh pure full

bench:
	./scripts/bench.sh

.PHONY: api-check api-update
api-check:
	python3 scripts/api-baseline.py

api-update:
	python3 scripts/api-baseline.py --update
