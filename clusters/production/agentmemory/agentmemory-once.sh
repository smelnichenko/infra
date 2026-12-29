#!/usr/bin/env bash
# agentmemory-once.sh - the Secrets agentmemory's Deployment reads, made once in namespace schnappy-production. Their
# values go to kubectl on stdin and are printed nowhere: not on the screen, not in a variable of this script, not in a
# command line. Run before the agentmemory application is merged: its pod waits for them.
#
#   agentmemory-llm    CLAUDE_CODE_OAUTH_TOKEN: the operator's Claude token (`claude setup-token`), read from this
#                      script's stdin - its first line
#   agentmemory-keys   AGENTMEMORY_SECRET: the bearer secret of the REST API, the MCP server and the viewer's API
#                      calls - random
#
# The token is the one the agents' boxes on karabas already use, in the file agent-box reads it from:
#
#   ssh karabas 'sed -n "s/^CLAUDE_CODE_OAUTH_TOKEN=//p" ~/.config/agent-box/claude.env' | ./agentmemory-once.sh
#
# The bearer secret goes on to toll on karabas, into the file agent-box reads it from (the box's toll_keys), again
# without showing it:
#
#   kubectl -n schnappy-production get secret agentmemory-keys -o jsonpath='{.data.AGENTMEMORY_SECRET}' | base64 -d \
#     | ssh karabas 'umask 077; { printf "AGENTMEMORY_SECRET="; cat; echo; } > ~/.config/agent-box/agentmemory.env'
#
# A person opening the viewer needs the same secret, typed into the page once.
#
# A Secret that exists is skipped: a new AGENTMEMORY_SECRET would lock out every client that holds the old one (toll on
# karabas, a browser that remembers it). To change one, delete it and run this again, then restart the pod.
set -euo pipefail
ns=schnappy-production
kubectl get namespace "$ns" >/dev/null 2>&1 || { echo "the namespace $ns is not there" >&2; exit 1; }

if kubectl -n "$ns" get secret agentmemory-llm >/dev/null 2>&1; then
  echo "agentmemory-llm exists: skipped"
else
  # python reads the token from this script's stdin itself and writes the Secret to kubectl's
  python3 -I -c '
import json, sys
token = sys.stdin.readline().strip()
if not token:
    sys.exit("no token on stdin: agentmemory-llm not made")
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
                  "metadata": {"name": "agentmemory-llm", "namespace": sys.argv[1]},
                  "stringData": {"CLAUDE_CODE_OAUTH_TOKEN": token}}))
' "$ns" | kubectl create -f - >/dev/null
  echo "agentmemory-llm made"
fi

if kubectl -n "$ns" get secret agentmemory-keys >/dev/null 2>&1; then
  echo "agentmemory-keys exists: skipped"
else
  python3 -I -c '
import json, secrets, sys
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
                  "metadata": {"name": "agentmemory-keys", "namespace": sys.argv[1]},
                  "stringData": {"AGENTMEMORY_SECRET": secrets.token_hex(32)}}))
' "$ns" </dev/null | kubectl create -f - >/dev/null
  echo "agentmemory-keys made"
fi
