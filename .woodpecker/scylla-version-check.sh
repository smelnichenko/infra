#!/bin/sh
# ScyllaDB's version, said twice in each data environment's values: scyllaOperator.version (the ScyllaCluster's - the
# version the cluster runs) and scylla.image (the schema Job's cqlsh, the cluster's own version). Renovate moved the image
# alone - the version had no annotation - so a "ScyllaDB release line" unit changed no ScyllaDB (2026-11-17's review).
# Both read here: equal, and the version annotated for Renovate (the same depName as the image), so one unit moves both.
set -eu
fail() { echo "scylla version check: FAIL: $*" >&2; exit 1; }
# image <file>: scylla.image's tag; version <file>: scyllaOperator.version; annotated <file>: the renovate line above it
image() { awk '/^[a-zA-Z]/ {s = ($0 ~ /^scylla:/)} s && /^  image: / {sub(/^  image: */, ""); sub(/^.*:/, ""); gsub(/"/, ""); print}' "$1"; }
version() { awk '/^[a-zA-Z]/ {s = ($0 ~ /^scyllaOperator:/)} s && /^  version: / {sub(/^  version: */, ""); gsub(/"/, ""); print}' "$1"; }
annotated() {
  awk '/^[a-zA-Z]/ {s = ($0 ~ /^scyllaOperator:/)} s && /^  version: / {print prev} {prev = $0}' "$1" \
    | grep -Eq '^ *# renovate: datasource=docker depName=scylladb/scylla *$'
}
check() {
  i=$(image "$1"); v=$(version "$1")
  [ -n "$i" ] && [ -n "$v" ] || fail "$1: scylla.image's tag '$i' or scyllaOperator.version '$v' not read"
  [ "$i" = "$v" ] || fail "$1: scylla.image $i, scyllaOperator.version $v - one version, both lines (Renovate moves them in one unit)"
  annotated "$1" || fail "$1: scyllaOperator.version without '# renovate: datasource=docker depName=scylladb/scylla' above it - Renovate never moves it"
  echo "scylla version check: OK ($1: $v)"
}
for f in clusters/production/schnappy-production-data/values.yaml clusters/production/schnappy-test-data/values.yaml; do
  check "$f"
done
# the check itself: two versions apart, and a version with no annotation, are refused
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
printf 'scylla:\n  image: scylladb/scylla:2026.2.10\nscyllaOperator:\n  # renovate: datasource=docker depName=scylladb/scylla\n  version: "2026.1.15"\n' > "$t/apart.yaml"
printf 'scylla:\n  image: scylladb/scylla:2026.1.15\nscyllaOperator:\n  version: "2026.1.15"\n' > "$t/bare.yaml"
for f in apart bare; do
  if (check "$t/$f.yaml") > /dev/null 2>&1; then fail "the fixture $f passed - the check would let it through"; fi
done
echo "scylla version check: OK (the check refuses versions apart and a version Renovate cannot see)"

# Scylla Manager and its agents, one version: Manager's own image and its backend cluster's agent (scylla-manager's
# values: image.tag, scylla.agentImage.tag) and each data environment's agents (scyllaOperator.agentVersion) - restated by
# hand, no Renovate annotation on any: one moved alone ran a Manager beside agents of another version (the data-operators
# review, 2026-11-29). A tag's digest is no part of its version.
mgr_image() { awk '/^[a-zA-Z]/ {s = ($0 ~ /^image:/)} s && /^  tag: / {sub(/^  tag: */, ""); sub(/@.*/, ""); gsub(/"/, ""); print}' "$1"; }
mgr_agent() { awk '/^[a-zA-Z]/ {s = ($0 ~ /^scylla:/); a = 0} s && /^  agentImage:/ {a = 1; next} s && /^  [a-zA-Z]/ {a = 0} a && /^    tag: / {sub(/^    tag: */, ""); sub(/@.*/, ""); gsub(/"/, ""); print}' "$1"; }
env_agent() { awk '/^[a-zA-Z]/ {s = ($0 ~ /^scyllaOperator:/)} s && /^  agentVersion: / {sub(/^  agentVersion: */, ""); sub(/@.*/, ""); gsub(/"/, ""); print}' "$1"; }
manager_check() {  # manager_check <scylla-manager values> <data environment values>...
  m=$(mgr_image "$1"); a=$(mgr_agent "$1"); [ -n "$m" ] && [ -n "$a" ] || fail "$1: Manager's image.tag '$m' or scylla.agentImage.tag '$a' not read"
  [ "$m" = "$a" ] || fail "$1: Manager $m, its backend's agent $a - one version"
  mf=$1; shift
  for f in "$@"; do
    e=$(env_agent "$f"); [ -n "$e" ] || fail "$f: scyllaOperator.agentVersion not read"
    [ "$e" = "$m" ] || fail "$f: agents $e, Manager $m ($mf) - one version"
  done
  echo "scylla version check: OK (Scylla Manager and its agents: $m)"
}
manager_check clusters/production/scylla-manager/values.yaml clusters/production/schnappy-production-data/values.yaml \
  clusters/production/schnappy-test-data/values.yaml
# the check itself: an environment's agents apart from Manager, and Manager apart from its backend's agent, are refused
printf 'image:\n  tag: 3.12.1@sha256:aa\nscylla:\n  agentImage:\n    tag: 3.12.1@sha256:bb\n' > "$t/mgr.yaml"
printf 'image:\n  tag: 3.13.0@sha256:aa\nscylla:\n  agentImage:\n    tag: 3.12.1@sha256:bb\n' > "$t/mgr-apart.yaml"
printf 'scyllaOperator:\n  version: "2026.1.16"\n  agentVersion: "3.12.1"\n' > "$t/env.yaml"
printf 'scyllaOperator:\n  version: "2026.1.16"\n  agentVersion: "3.13.0"\n' > "$t/env-apart.yaml"
(manager_check "$t/mgr.yaml" "$t/env.yaml") > /dev/null 2>&1 || fail "the fixture mgr+env (one version) refused"
for pair in "mgr.yaml env-apart.yaml" "mgr-apart.yaml env.yaml"; do
  set -- $pair
  if (manager_check "$t/$1" "$t/$2") > /dev/null 2>&1; then fail "the fixture $pair passed - the check would let it through"; fi
done
echo "scylla version check: OK (the check refuses Manager and its agents apart)"
