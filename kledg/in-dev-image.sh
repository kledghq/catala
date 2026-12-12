#!/bin/sh
# Runs a command in the dev image with the source tree at /src and `tsc`
# available: the TypeScript compiler is mounted from a node_modules on the
# host (TYPESCRIPT_DIR, default ~/code/kledg/node_modules/typescript), since
# the image has none and runs it with its own node.
ts=${TYPESCRIPT_DIR:-$HOME/code/kledg/node_modules/typescript}
root=$(cd "$(dirname "$0")/.." && pwd)
exec docker run --rm -v "$root":/src -v "$ts":/opt/typescript:ro kledg-catala-dev sh -c '
printf "#!/bin/sh\nexec node /opt/typescript/bin/tsc \"\$@\"\n" > /tmp/tsc && chmod +x /tmp/tsc
export PATH=/tmp:/src/_install/bin:$PATH
cd /src && '"$*"
