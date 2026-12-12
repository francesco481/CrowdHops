#!/usr/bin/env python3
import argparse
import csv
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = Path(__file__).resolve().parent
LIMIT = 16 * 1024 * 1024
LINE = 8192
MAX_INT = 2 ** 53 - 1
KINDS = ('synthetic', 'simulation', 'physical')
REQUIRED = set('v session node boot seq mono_us event'.split())
EVENTS = set('start stop discover link_up link_down create tx rx store forward display ack duplicate expire retry role sample clock lifecycle'.split())
TRANSPORT = set('ble aware direct lan'.split())
LIFECYCLE = set('foreground background locked suspended terminated relaunched low_power'.split())
ENUMS = {
    'event': EVENTS, 'node': set('ABCDEF'), 'peer': set('ABCDEF'),
    'transport': TRANSPORT, 'mode': TRANSPORT | {'auto'}, 'state': LIFECYCLE,
    'ack_kind': {'local', 'custody', 'recipient'}, 'traffic': {'data', 'control', 'telemetry'},
    'role': {'member', 'relay', 'backup', 'none'},
}
CONFIG_ENUMS = {'routing': {'cluster', 'leaderless', 'flooding'}, 'lifecycle': LIFECYCLE}
CONFIG_INT = set('message_count duration_s message_bytes position_interval_s seed'.split())
COUNTERS = set('seq mono_us bytes queue ram_bytes rtt_us uncertainty_us protocol_version lost cluster'.split())
TOKEN = re.compile(r'[A-Za-z0-9_-]{1,64}')
VERSION = re.compile(r'[0-9]{1,6}(?:\.[0-9]{1,6}){0,3}')
OPTIONAL = (set(ENUMS) | COUNTERS | set(
    'msg app_version config rssi_dbm battery_pct cpu_pct offset_us drift_ppm'.split()
)) - REQUIRED


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('duplicate key')
        result[key] = value
    return result


def numeric(value, low, high, integral=False):
    if (type(value) is int or (type(value) is float and not integral)) and low <= value <= high:
        return
    raise ValueError('numeric range')


def choice(value, options):
    if not isinstance(value, str) or value not in options:
        raise ValueError('enumeration')


def validate(raw):
    obj = json.loads(raw.decode('utf-8'), object_pairs_hook=unique)
    if not isinstance(obj, dict) or not REQUIRED <= obj.keys() or obj.keys() - REQUIRED - OPTIONAL:
        raise ValueError('fields')
    numeric(obj['v'], 1, 1, True)
    for key, choices in ENUMS.items():
        if key in obj:
            choice(obj[key], choices)
    for key in ('session', 'boot', 'msg'):
        if key in obj and (not isinstance(obj[key], str) or TOKEN.fullmatch(obj[key]) is None):
            raise ValueError('token')
    for key in COUNTERS & obj.keys():
        numeric(obj[key], int(key in ('seq', 'protocol_version')), 9999 if key == 'cluster' else MAX_INT, True)
    ranges = {'rssi_dbm': (-127, 20, True), 'battery_pct': (0, 100, False),
              'cpu_pct': (0, 100, False), 'offset_us': (-MAX_INT, MAX_INT, True),
              'drift_ppm': (-10000, 10000, False)}
    for key, bounds in ranges.items():
        if key in obj:
            numeric(obj[key], *bounds)
    if ('offset_us' in obj) != ('uncertainty_us' in obj):
        raise ValueError('clock pair')
    if 'offset_us' in obj and abs(obj['mono_us'] + obj['offset_us']) > MAX_INT:
        raise ValueError('clock range')
    if {'app_version', 'protocol_version', 'mode', 'config'} & obj.keys() and obj['event'] != 'start':
        raise ValueError('start metadata')
    if 'app_version' in obj and (not isinstance(obj['app_version'], str) or not VERSION.fullmatch(obj['app_version'])):
        raise ValueError('version')
    if 'config' in obj:
        config = obj['config']
        if not isinstance(config, dict) or config.keys() - CONFIG_INT - CONFIG_ENUMS.keys() - {'rate_hz'}:
            raise ValueError('configuration')
        for key in CONFIG_INT & config.keys():
            numeric(config[key], 0, MAX_INT, True)
        for key in CONFIG_ENUMS.keys() & config.keys():
            choice(config[key], CONFIG_ENUMS[key])
        if 'rate_hz' in config:
            numeric(config['rate_hz'], 0, MAX_INT)
    return obj


def connect(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path)
    conn.execute('PRAGMA journal_mode=WAL')
    conn.execute('PRAGMA foreign_keys=ON')
    conn.executescript('''
        CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, kind TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS events (
            session TEXT NOT NULL REFERENCES sessions(id), node TEXT NOT NULL, boot TEXT NOT NULL,
            seq INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY (session,node,boot,seq));
        CREATE TABLE IF NOT EXISTS diagnostics (
            id INTEGER PRIMARY KEY, inserted INTEGER, duplicate INTEGER, conflict INTEGER, invalid INTEGER);
    ''')
    return conn


def ingest(conn, source, kind):
    counts = dict(inserted=0, duplicate=0, conflict=0, invalid=0)
    consumed = 0
    with conn:
        while raw := source.readline(LINE + 1):
            consumed += len(raw)
            too_long = len(raw) > LINE
            while not raw.endswith(b'\n') and too_long and raw and consumed <= LIMIT:
                raw = source.readline(LINE + 1)
                consumed += len(raw)
            if consumed > LIMIT:
                raise ValueError('export exceeds 16 MiB')
            try:
                if too_long or not raw.endswith(b'\n') or raw.endswith(b'\r\n'):
                    raise ValueError('line framing')
                event = validate(raw)
            except (ValueError, RecursionError):
                counts['invalid'] += 1
                continue
            body = json.dumps(event, sort_keys=True, separators=(',', ':'), allow_nan=False)
            key = tuple(event[k] for k in ('session', 'node', 'boot', 'seq'))
            conn.execute('INSERT OR IGNORE INTO sessions VALUES (?,?)', (key[0], kind))
            if conn.execute('SELECT kind FROM sessions WHERE id=?', key[:1]).fetchone()[0] != kind:
                counts['conflict'] += 1
                continue
            row = conn.execute('SELECT body FROM events WHERE session=? AND node=? AND boot=? AND seq=?', key).fetchone()
            if row:
                counts['duplicate' if row[0] == body else 'conflict'] += 1
            else:
                conn.execute('INSERT INTO events VALUES (?,?,?,?,?)', (*key, body))
                counts['inserted'] += 1
        conn.execute('INSERT INTO diagnostics (inserted,duplicate,conflict,invalid) VALUES (?,?,?,?)', tuple(counts.values()))
    return counts


def snapshot(conn):
    kinds = dict(conn.execute('SELECT id,kind FROM sessions'))
    counts = conn.execute('SELECT SUM(inserted),SUM(duplicate),SUM(conflict),SUM(invalid) FROM diagnostics').fetchone()
    return dict(sessions=kinds, imports=dict(zip(('inserted','duplicate','conflict','invalid'), (n or 0 for n in counts))),
                events=[json.loads(body) for (body,) in conn.execute(
                    'SELECT body FROM events ORDER BY session,node,boot,seq')])


def serve(path, port, live):
    host_header = f'127.0.0.1:{port}'

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.headers.get('Host') != host_header:
                self.send_error(403)
                return
            routes = {'/': ('index.html', 'text/html'), '/app.js': ('app.js', 'text/javascript'), '/metrics.mjs': ('metrics.mjs', 'text/javascript'),
                      '/style.css': ('style.css', 'text/css')}
            if self.path == '/api/data':
                with closing(connect(path)) as conn, conn:
                    conn.execute('BEGIN')
                    data = snapshot(conn)
                data['live'] = live
                mime, body = 'application/json', json.dumps(data).encode()
            elif self.path in routes:
                name, mime = routes[self.path]
                body = (ROOT / name).read_bytes()
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header('Content-Type', mime + '; charset=utf-8')
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.send_header('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(('127.0.0.1', port), Handler) as server:
        print(f'http://{host_header}/', flush=True)
        server.serve_forever()


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument('--db', type=Path, default=ROOT / '.local' / 'events.sqlite')
    actions = parser.add_subparsers(dest='action', required=True)
    importer = actions.add_parser('import')
    importer.add_argument('--kind', required=True, choices=KINDS)
    importer.add_argument('file', help='JSONL sau - pentru stdin')
    exporter = actions.add_parser('export')
    exporter.add_argument('format', choices=('json', 'csv'))
    server = actions.add_parser('serve')
    server.add_argument('--port', type=int, default=8765, choices=range(1024, 65536), metavar='1024–65535')
    server.add_argument('--live', action='store_true')
    args = parser.parse_args()
    try:
        if args.action == 'serve':
            with closing(connect(args.db)):
                pass
            serve(args.db, args.port, args.live)
            return 0
        with closing(connect(args.db)) as conn:
            if args.action == 'import':
                source = sys.stdin.buffer if args.file == '-' else open(args.file, 'rb')
                with closing(source):
                    counts = ingest(conn, source, args.kind)
                print(json.dumps(counts))
                return 2 if counts['invalid'] or counts['conflict'] else 0
            data = snapshot(conn)
            if args.format == 'json':
                json.dump(data, sys.stdout, indent=2)
                print()
            else:
                writer = csv.DictWriter(sys.stdout, fieldnames=['source'] + sorted(REQUIRED | OPTIONAL))
                writer.writeheader()
                for event in data['events']:
                    row = dict(event, source=data['sessions'][event['session']])
                    if 'config' in row:
                        row['config'] = json.dumps(row['config'], sort_keys=True)
                    writer.writerow(row)
    except KeyboardInterrupt:
        return 0
    except (OSError, sqlite3.Error, ValueError):
        print('Operația a eșuat. Verifică portul, accesul local sau limita exportului.', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
