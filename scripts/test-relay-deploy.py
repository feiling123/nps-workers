"""Exercise the deployment wrapper in an isolated tree, with no real Wrangler."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory(prefix="relay test ") as directory:
    root = Path(directory)
    for source in ("scripts/relay-deploy.sh", "cloud/relay/wrangler.jsonc"):
        (root / source).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, root / source)
    stub = root / "cloud/deploy/node_modules/.bin/wrangler"
    stub.parent.mkdir(parents=True)
    stub.write_text("""#!/bin/sh
set -eu
case "$1" in
  whoami) exit 0 ;;
  deploy)
    test "$(pwd -P)" = "$EXPECTED_DIR"
    test "$2" = --config && test "$3" = wrangler.jsonc && test -s "$3"
    echo https://synthetic.test.workers.dev
    exit "$RESULT" ;;
  *) exit 42 ;;
esac
""")
    stub.chmod(0o700)
    for status in (0, 43):
        env = dict(PATH=os.environ["PATH"], EXPECTED_DIR=str(root.resolve() / "cloud/relay"),
                   RESULT=str(status), ADMIN_PATH="/owner", RELAY_PATH="/tunnel")
        result = subprocess.run(["sh", root / "scripts/relay-deploy.sh"], cwd=root.parent,
                                env=env, capture_output=True, text=True, timeout=10)
        assert result.returncode == status, result.stderr
        if status:
            assert "部署完成" not in result.stdout
        else:
            assert "https://synthetic.test.workers.dev/owner/devices" in result.stdout
            assert "wss://synthetic.test.workers.dev/tunnel" in result.stdout
print("PASS: isolated Wrangler path, custom endpoints and deployment failure propagation")
