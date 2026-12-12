import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from contextlib import closing

from telemetry import connect, ingest, snapshot, validate, serve


class ImportProbe(unittest.TestCase):
    def test_duplicates_conflict_restart_and_gap(self):
        fixture = Path(__file__).with_name('synthetic.jsonl').read_bytes()
        rows = fixture.splitlines(keepends=True)
        changed = json.loads(rows[0])
        changed['mono_us'] = 1
        with tempfile.TemporaryDirectory() as folder:
            db = Path(folder) / 'probe.sqlite'
            with closing(connect(db)) as conn:
                first = ingest(conn, io.BytesIO(rows[0] + b''.join(rows[2:])), 'synthetic')
                self.assertEqual(first['inserted'], 26)
            with closing(connect(db)) as conn:
                self.assertEqual(ingest(conn, io.BytesIO(rows[0] + json.dumps(changed).encode() + b'\n'), 'synthetic'),
                                 dict(inserted=0, duplicate=1, conflict=1, invalid=0))
                events = snapshot(conn)['events']
                self.assertEqual([x['seq'] for x in events if x['node'] == 'A'][:2], [1, 3])
                self.assertEqual(len([x for x in events if x['node'] == 'F' and x['seq'] == 1]), 2)
                self.assertEqual(ingest(conn, io.BytesIO(fixture), 'synthetic')['inserted'], 1)
                self.assertEqual(ingest(conn, io.BytesIO(fixture), 'synthetic')['duplicate'], 27)
                self.assertEqual(ingest(conn, io.BytesIO(fixture), 'physical')['conflict'], 27)

    def test_invalid_framing_and_private_fields(self):
        valid = b'{"v":1,"session":"s","node":"A","boot":"r","seq":1,"mono_us":0,"event":"start"}'
        with tempfile.TemporaryDirectory() as folder, closing(connect(Path(folder) / 'probe.sqlite')) as conn:
            data = b'\xff\n' + b'x'*9000 + b'\n' + valid[:-1] + b',"text":"synthetic"}\n' + valid
            self.assertEqual(ingest(conn, io.BytesIO(data), 'synthetic')['invalid'], 4)
        for addition in (b',"seq":1', b',"offset_us":10', b',"rssi_dbm":true', b',"battery_pct":NaN'):
            with self.assertRaises(ValueError):
                validate(valid[:-1] + addition + b'}')


    def test_dashboard_routes_without_socket(self):
        class FakeServer:
            def __init__(self, address, handler):
                self.address = address
                self.handler = handler

            def __enter__(self):
                return self

            def __exit__(self, *_):
                pass

            def serve_forever(self):
                self_outer.assertEqual(self.address, ('127.0.0.1', 8765))
                for path, host, status in (
                    ('/api/data', '127.0.0.1:8765', 200),
                    ('/app.js', '127.0.0.1:8765', 200),
                    ('/metrics.mjs', '127.0.0.1:8765', 200),
                    ('/api/data', 'external.invalid', 403),
                    ('/synthetic.jsonl', '127.0.0.1:8765', 404),
                ):
                    handler = object.__new__(self.handler)
                    handler.headers = {'Host': host}
                    handler.path = path
                    handler.wfile = io.BytesIO()
                    codes = []
                    handler.send_response = codes.append
                    handler.send_error = codes.append
                    handler.send_header = lambda *_: None
                    handler.end_headers = lambda: None
                    handler.do_GET()
                    self_outer.assertEqual(codes, [status])
                    if path == '/api/data' and status == 200:
                        body = json.loads(handler.wfile.getvalue())
                        self_outer.assertTrue(body['live'])
                        self_outer.assertEqual(len(body['events']), 27)

        self_outer = self
        with tempfile.TemporaryDirectory() as folder:
            db = Path(folder) / 'probe.sqlite'
            with closing(connect(db)) as conn, Path(__file__).with_name('synthetic.jsonl').open('rb') as fixture:
                ingest(conn, fixture, 'synthetic')
            with patch('telemetry.ThreadingHTTPServer', FakeServer):
                serve(db, 8765, True)


if __name__ == '__main__':
    unittest.main()
