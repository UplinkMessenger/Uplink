"""Read only relay authentication switches. Run in isolated mode on the host under the deploy lock."""
import datetime
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit


def policy(path, live=False):
    if path == '-':
        return set(), False, None
    try:
        data = Path(path).read_bytes()
    except FileNotFoundError:
        if not live and path == '/etc/ghost-relay/env':
            return set(), False, None
        raise
    if not data:
        sys.exit('Cannot verify an empty relay environment')
    flags = {}
    for raw in data.split(b'\0' if live else b'\n'):
        key, _, value = raw.strip().partition(b'=')
        key = key.strip()
        if key in (b'GHOST_ACCT_APPROVAL', b'GHOST_HUB_NAMES', b'GHOST_PUBLIC_HUB'):
            if key in flags:
                sys.exit('Duplicate relay policy setting')
            flags[key] = value.strip().strip(b'"\'').decode('ascii')
    names = set()
    for name in flags.get(b'GHOST_HUB_NAMES', '').lower().split(','):
        name = name.strip()
        if name:
            if len(name) > 200 or not re.fullmatch(r'[a-z0-9.-]+(:[0-9]{1,5})?', name):
                sys.exit('Invalid GHOST_HUB_NAMES entry')
            names.add(re.sub(r':(443|80)$', '', name))
    public = urlsplit(flags.get(b'GHOST_PUBLIC_HUB', '')).netloc
    return names, flags.get(b'GHOST_ACCT_APPROVAL') == '1', re.sub(r':(443|80)$', '', public)


def check(mode, role, ready, exception, staged, installed, process):
    desired = policy(staged)
    names, approval, public = desired
    if mode == 'verify':
        if process == '-' or policy(process, live=True) != desired:
            sys.exit('Running relay authentication policy differs from the staged settings')
        print('Verified running relay authentication settings')
        return
    if mode != 'check' or role not in ('account', 'regional', 'private'):
        sys.exit('Invalid relay deployment policy')
    old = policy(installed)
    current = policy(process, live=True) if process != '-' else old
    previous = old[0] | current[0]
    if ready != 'yes' and ((names and not current[0]) or (approval and not current[1])):
        sys.exit('Confirm v2 and approval client support before enabling controls with --clients-ready')
    waived = set()
    if exception != '-':
        match = re.fullmatch(r'(hub|approval|both):([A-Z][A-Z0-9]+-[0-9]+)@(\d{4}-\d{2}-\d{2})', exception)
        if not match or datetime.date.fromisoformat(match[3]) < datetime.datetime.now(datetime.timezone.utc).date():
            sys.exit('Invalid or overdue relay policy review')
        waived = {'hub', 'approval'} if match[1] == 'both' else {match[1]}
    if 'hub' not in waived and (not previous.issubset(names) or
                                (role != 'private' and not names) or (public and public not in names)):
        sys.exit('GHOST_HUB_NAMES must retain the existing names and include the public hub')
    if 'approval' not in waived and (role == 'account' or old[1] or current[1]) and not approval:
        sys.exit('GHOST_ACCT_APPROVAL=1 required for this deployment')


if __name__ == '__main__':
    try:
        check(*sys.argv[1:])
    except (OSError, ValueError):
        sys.exit('Cannot verify relay authentication settings or review date')
