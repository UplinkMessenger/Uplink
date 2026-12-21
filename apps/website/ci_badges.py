"""Refresh public CI badges without credentials or requests from visitors."""
import json
import os
import sys
import time
from html import escape
from pathlib import Path
from urllib.request import Request, urlopen

STATES = {
    'success': ('passing', '#69ebbc', 'M-4 0l2.7 2.8L4-3'),
    'failure': ('failing', '#ff8995', 'M-3-3l6 6m0-6l-6 6'),
    'neutral': ('neutral', '#c0c8df', 'M-3 0h6'),
    'skipped': ('skipped', '#c0c8df', 'M-3 0h6'),
    'stale': ('stale', '#ffcb72', 'M0-4v4l3 1'),
    'unknown': ('unknown', '#c0c8df', 'M-3 0h6'),
}


def fetch(url):
    request = Request(url, headers={'User-Agent': 'Uplink-CI-badges', 'Accept': 'application/vnd.github+json'})
    with urlopen(request, timeout=10) as response:
        return json.load(response)


def latest(repo, workflow, get=fetch):
    base = f'https://api.github.com/repos/UplinkMessenger/{repo}/actions/workflows/{workflow}/runs'
    for page in range(1, 11):
        data = get(f'{base}?branch=main&status=completed&per_page=100&page={page}')
        for run in data['workflow_runs']:
            if (run['head_branch'] == 'main' and run['status'] == 'completed'
                    and run['event'] not in ('pull_request', 'pull_request_target')
                    and run['conclusion'] and run['conclusion'] != 'cancelled'):
                return {'run': int(run['id']), 'conclusion': run['conclusion'], 'sha': run['head_sha']}
        if page * 100 >= data['total_count']:
            return {'conclusion': 'unknown'}
    raise ValueError('Run history incomplete')


def svg(label, result):
    state = result['conclusion']
    word, color, path = STATES.get(state, STATES['failure'])
    # Measure the allowlisted labels in approximate 12px sans-serif units.
    def width(text):
        return round(sum(4 if c in ' ilIjtfr' else 10 if c in 'WMmw' else 7.1 for c in text))
    split = 40 + width(label)
    w = split + 39 + width(word)
    title = escape(f'{label} CI · {word}')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="26" viewBox="0 0 {w} 26" role="img" aria-label="{title}">
<title>{title}</title>
<rect x=".5" y=".5" width="{w-1}" height="25" rx="8" fill="#171b29" stroke="#353c53"/>
<path fill="#acafff" d="M8 13l8-8 8 8-8 8z"/><path fill="#7674ec" d="M8 13h16l-8 8z"/><path fill="#e8eaff" d="M16 5v8H8z"/>
<path stroke="#393e55" d="M{split} 6v14"/>
<g transform="translate({split+15} 13)"><circle r="8" fill="{color}" fill-opacity=".14"/>
<path d="{path}" fill="none" stroke="{color}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></g>
<g font-family="DejaVu Sans,Verdana,sans-serif" font-size="12" font-weight="600">
<text x="30" y="17" fill="#f1f3ff" textLength="{width(label)}" lengthAdjust="spacingAndGlyphs">{escape(label)}</text>
<text x="{split+28}" y="17" fill="{color}" textLength="{width(word)}" lengthAdjust="spacingAndGlyphs">{word}</text>
</g></svg>"""


def write(file, text):
    if file.exists() and file.read_text() == text:
        return
    tmp = file.with_suffix(file.suffix + '.tmp')
    tmp.write_text(text)
    os.replace(tmp, file)


def refresh(directory, badges, now, get=fetch):
    public = directory / 'public'
    public.mkdir(exist_ok=True)
    cache = directory / 'state.json'
    saved = json.loads(cache.read_text()) if cache.exists() else {}
    errors = []
    for key, badge in badges.items():
        prior = saved.get(key, {})
        # 15 + 5 + 24 requests per hour, leaving headroom for retries.
        interval = {'uplink': 4, 'live-relays': 12}.get(key, 45) * 60
        if now >= prior.get('next', 0):
            try:
                result = latest(badge['repo'], badge['workflow'], get)
                prior = dict(result, checked=now, next=now + interval)
            except (OSError, ValueError, KeyError, TypeError) as error:
                errors.append(f'{key}: {error}')
                prior['next'] = now + max(interval, 600)
            saved[key] = prior
        result = prior if prior.get('checked') else {'conclusion': 'unknown'}
        if now - prior.get('checked', now) > 7200:
            result = {'conclusion': 'stale'}
        write(public / (key + '.svg'), svg(badge['label'], result))
    write(cache, json.dumps(saved, sort_keys=True))
    return errors


if __name__ == '__main__':
    config = json.loads(Path(__file__).with_name('badges.json').read_text())
    failures = refresh(Path(sys.argv[1]), config, int(time.time()))
    if failures:
        sys.exit('\n'.join(failures))
