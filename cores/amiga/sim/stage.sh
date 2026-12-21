#!/bin/sh
# stage.sh <core id>: prints the stage of that core (tools/build_core.sh <id> --stage-only -> build/<id>/stage), staging it first when it is missing.
# The stage has the shape of MultiCore's tree: the core's own files and the foundation files its blocks.lock names, at their old paths
# (cores/<id>/rtl/..., cores/common/, host/, vendor/gideon/). The benches read the RTL there, not in cores/<id>/ alone.
repo=$(cd "$(dirname "$0")/../../.." && pwd)
id=${1:?usage: stage.sh <core id>}
st=$repo/build/$id/stage
[ -f "$st/cores/$id/layer2_$id.v" ] || "$repo/tools/build_core.sh" "$id" --stage-only >&2 || exit 1
echo "$st"
