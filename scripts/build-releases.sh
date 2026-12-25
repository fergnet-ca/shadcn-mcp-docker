#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
: "${GHCR_TOKEN:?}" "${GITHUB_ACTOR:?}" "${GITHUB_REPOSITORY:?}" "${RUNNER_TEMP:?}"
image="ghcr.io/${GITHUB_REPOSITORY,,}"
upstream="https://github.com/Jpisnice/shadcn-ui-mcp-server.git"
tmp="$(mktemp -d "${RUNNER_TEMP}/shadcn-mcp-build.XXXXXX")"
smoke=""
export DOCKER_CONFIG="$tmp/docker"
mkdir -m 700 "$DOCKER_CONFIG"
cleanup() {
  if [[ -n "$smoke" ]]; then docker rm -f "$smoke" >/dev/null 2>&1 || true; fi
  docker logout ghcr.io >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
}
trap cleanup EXIT
releases="$(git ls-remote --tags --refs "$upstream" | python3 -c 'import re,sys; tags=[]
for line in sys.stdin:
    match=re.search(r"refs/tags/v(\d+)\.(\d+)\.(\d+)\s*$",line)
    if match:
        v=tuple(map(int,match.groups()))
        if v >= (3,0,0): tags.append(v)
if not tags: raise SystemExit("No eligible stable releases")
for v in sorted(set(tags)): print("v"+".".join(map(str,v)))')"
mapfile -t tags <<< "$releases"
publish="${PUBLISH:-true}"
if [[ "$publish" != true ]]; then
  # Test build: newest release only, forced through build+smoke, nothing pushed.
  tags=("${tags[${#tags[@]}-1]}")
  echo "Test build (publish=false): building ${tags[0]} only; no images will be pushed"
fi
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io --username "$GITHUB_ACTOR" --password-stdin
unset GHCR_TOKEN
for tag in "${tags[@]}"; do
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
  version="${tag#v}"
  target="$image:$version"
  if [[ "$publish" == true ]] && docker manifest inspect "$target" >/dev/null 2>&1; then
    echo "Already published: $target"
    continue
  fi
  source_dir="$tmp/source-$version"
  git clone --depth 1 --single-branch --branch "$tag" "$upstream" "$source_dir"
  revision="$(git -C "$source_dir" rev-parse HEAD)"
  test "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$source_dir/package.json")" = "$version"
  docker build --pull --platform linux/amd64 \
    --label "org.opencontainers.image.source=https://github.com/$GITHUB_REPOSITORY" \
    --label "org.opencontainers.image.revision=$revision" \
    --label "org.opencontainers.image.version=$version" \
    --label "org.opencontainers.image.url=https://github.com/Jpisnice/shadcn-ui-mcp-server/releases/tag/$tag" \
    -t "$target" "$source_dir"
  docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint node "$target" -e 'if(process.getuid()===0 || require("/app/package.json").version!==process.argv[1]) process.exit(1)' "$version"
  smoke="shadcn-mcp-ci-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-${version//./-}"
  docker run -d --name "$smoke" --network none --cap-drop ALL --security-opt no-new-privileges "$target" >/dev/null
  ready=false
  for attempt in {1..40}; do
    if docker exec "$smoke" node -e 'fetch("http://127.0.0.1:7423/health").then(r=>{if(!r.ok)process.exit(1)}).catch(()=>process.exit(1))' 2>/dev/null; then ready=true; break; fi
    sleep 1
  done
  if [[ "$ready" != true ]]; then docker logs --tail 40 "$smoke"; exit 1; fi
  docker exec "$smoke" node -e 'const url="http://127.0.0.1:7423/mcp"; const headers={"Content-Type":"application/json",Accept:"application/json, text/event-stream"}; async function request(id,method,params){let r=await fetch(url,{method:"POST",headers,body:JSON.stringify({jsonrpc:"2.0",id,method,params})}); if(!r.ok)throw Error("HTTP "+r.status); let t=await r.text(); let j=JSON.parse(t.startsWith("{")?t:t.split("\n").find(x=>x.startsWith("data:")).slice(5)); if(j.error||!j.result)throw Error("MCP "+method+" failed"); return j.result;} (async()=>{let i=await request(1,"initialize",{protocolVersion:"2025-03-26",capabilities:{},clientInfo:{name:"ci-smoke",version:"1"}}); if(!i.serverInfo)throw Error("Missing serverInfo"); let l=await request(2,"tools/list",{}); if(!l.tools?.length)throw Error("No tools"); console.log("MCP initialize and tools/list passed:",l.tools.length);})().catch(e=>{console.error(e.message);process.exit(1)})'
  docker rm -f "$smoke" >/dev/null
  smoke=""
  if [[ "$publish" == true ]]; then
    if ! docker manifest inspect "$target" >/dev/null 2>&1; then docker push "$target"; fi
  else
    echo "Test build: $target built and smoke-tested, not pushed"
  fi
done

if [[ "$publish" != true ]]; then
  echo "Test build: :latest not updated (publish=false)"
  exit 0
fi
newest="${tags[${#tags[@]}-1]#v}"
docker manifest inspect "$image:$newest" > "$tmp/current.json"
if ! docker manifest inspect "$image:latest" > "$tmp/latest.json" 2>/dev/null || ! cmp -s "$tmp/current.json" "$tmp/latest.json"; then
  docker pull "$image:$newest"
  docker tag "$image:$newest" "$image:latest"
  docker push "$image:latest"
else
  echo "latest already points to $newest"
fi
