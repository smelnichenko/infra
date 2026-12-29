#!/usr/bin/env bash
# hindsight-once.sh - the Secrets Hindsight's chart reads, made once in namespace hindsight. Their values go to kubectl
# on stdin and are printed nowhere: not on the screen, not in a variable of this script, not in a command line. Run
# after hindsight-database has made the namespace; the pods of the chart wait for them.
#
#   hindsight-llm   HINDSIGHT_API_LLM_API_KEY: the operator's Claude token (`claude setup-token`), read from this
#                   script's stdin - its first line
#   hindsight-keys  HINDSIGHT_API_TENANT_API_KEY (the bearer key of the API and its MCP server), the same key as
#                   HINDSIGHT_CP_DATAPLANE_API_KEY (the control plane's calls to the API), HINDSIGHT_CP_ACCESS_KEY (the
#                   control plane's login): random
#
# The token is the one the agents' boxes on karabas already use, in the file agent-box reads it from:
#
#   ssh karabas 'sed -n "s/^CLAUDE_CODE_OAUTH_TOKEN=//p" ~/.config/agent-box/claude.env' | ./hindsight-once.sh
#
# A Secret that exists is skipped: a new HINDSIGHT_API_TENANT_API_KEY would lock out every client that holds the old
# one (toll on karabas). To change one, delete it and run this again, then restart the pods.
set -euo pipefail
ns=hindsight
kubectl get namespace "$ns" >/dev/null 2>&1 || { echo "the namespace $ns is not there yet: hindsight-database makes it" >&2; exit 1; }

if kubectl -n "$ns" get secret hindsight-llm >/dev/null 2>&1; then
  echo "hindsight-llm exists: skipped"
else
  # python reads the token from this script's stdin itself and writes the Secret to kubectl's
  python3 -I -c '
import json, sys
token = sys.stdin.readline().strip()
if not token:
    sys.exit("no token on stdin: hindsight-llm not made")
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
                  "metadata": {"name": "hindsight-llm", "namespace": sys.argv[1]},
                  "stringData": {"HINDSIGHT_API_LLM_API_KEY": token}}))
' "$ns" | kubectl create -f - >/dev/null
  echo "hindsight-llm made"
fi

if kubectl -n "$ns" get secret hindsight-keys >/dev/null 2>&1; then
  echo "hindsight-keys exists: skipped"
else
  python3 -I -c '
import json, secrets, sys
api = secrets.token_hex(32)
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
                  "metadata": {"name": "hindsight-keys", "namespace": sys.argv[1]},
                  "stringData": {"HINDSIGHT_API_TENANT_API_KEY": api, "HINDSIGHT_CP_DATAPLANE_API_KEY": api,
                                 "HINDSIGHT_CP_ACCESS_KEY": secrets.token_hex(16)}}))
' "$ns" </dev/null | kubectl create -f - >/dev/null
  echo "hindsight-keys made"
fi
