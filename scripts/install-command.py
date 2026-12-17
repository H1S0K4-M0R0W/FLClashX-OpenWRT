"""Generate a pinned command from the exact installer in a checked-out commit."""
import argparse
import hashlib
from pathlib import Path
import re
import shlex

p = argparse.ArgumentParser()
p.add_argument("repo")
p.add_argument("commit")
p.add_argument("--shell", choices=["sh", "bash"], default="sh")
p.add_argument("--dry-run", action="store_true")
p.add_argument("--bundle", type=Path, help="directory containing the signed GitHub feed")
a = p.parse_args()
if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+", a.repo) or not re.fullmatch(r"[a-f0-9]{40}", a.commit):
    p.error("expected owner/repository and full commit SHA")
installer = a.bundle / "scripts/install.sh" if a.bundle else Path(__file__).with_name("install.sh")
data = installer.read_bytes()
base = f"https://raw.githubusercontent.com/{a.repo}/{a.commit}"
env = f"FCX_FEED={base} " if a.bundle else ""
if not 0 < len(data) <= 16384 or b"\0" in data:
    p.error("installer must be text up to 16 KiB")
url = f"https://raw.githubusercontent.com/{a.repo}/{a.commit}/scripts/install.sh"
# A non-newline suffix preserves trailing LF in shell command substitution.
# Read one byte beyond the expected frame so oversize responses fail closed.
body = (
    f'set -eu; export LC_ALL=C; x=$( (curl -q -fsS --proto =https --max-time 30 {url} && printf OK || printf NO) | head -c {len(data)+3}); '
    f'[ "${{#x}}" = {len(data)+2} ] && [ "${{x%OK}}" != "$x" ] || exit 1; '
    'x=${x%OK}; h=$(printf %s "$x" | sha256sum); '
    f'[ "${{h%% *}}" = {hashlib.sha256(data).hexdigest()} ] || exit 1; '
    f'printf %s "$x" | {env}{a.shell} -s' + (' -- --dry-run' if a.dry_run else '')
)
print(a.shell + " -c " + shlex.quote(body))
