#!/usr/bin/env python3
"""Offline tests. Run after scripts/build-app.sh --build-only on macOS."""
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
PAGE = ROOT / "dist/ChatX.app/Contents/Resources/Transcript/index.html"


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        name = json.loads(self.rfile.read(int(self.headers["Content-Length"])))['model']
        expected = '/v1/chat/completions' if name in ('chat', 'chaterror', 'limited') else '/v1/responses'
        if self.path != expected or name == 'disabled':
            self.send_error(400)
            return
        text = {'type': 'response.output_text.delta', 'delta': 'OK'}
        done = {'type': 'response.completed', 'response': {'status': 'completed'}}
        error = {'message': 'mock failure'}
        failed = {'type': 'response.failed', 'response': {'error': error}}
        final = {'type': 'response.completed', 'response': {'output': [
            {'content': [{'type': 'output_text', 'text': 'OK'}]}]}}
        searches = [{'type': 'response.web_search_call.in_progress', 'item_id': i} for i in ('a', 'b')]
        events = {
            'ok': [text, final], 'final': [final], 'searches': searches + [text, done],
            'chat': [{'choices': [{'delta': {'content': 'OK'}, 'finish_reason': 'stop'}]}],
            'limited': [{'choices': [{'delta': {'content': 'OK'}, 'finish_reason': 'length'}]}],
            'failed': [failed], 'partial': [text, failed], 'empty': [], 'cut': [text],
            'chaterror': [{'error': error}], 'exaDecision': [failed], 'eventError': [error],
            'incomplete': [text, {'type': 'response.incomplete'}], 'malformed': [text],
        }[name]
        body = 'event: error\n' if name == 'eventError' else ''
        body += ''.join('data: ' + json.dumps(row) + '\n\n' for row in events)
        if name == 'malformed':
            body += 'data: {\n\n'
        if name not in ('cut', 'final', 'chat'):
            body += 'data: [DONE]\n\n'
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Content-Length', str(len(body.encode())))
        self.end_headers()
        self.wfile.write(body.encode())


def main():
    if not PAGE.is_file():
        raise SystemExit('Run ./scripts/build-app.sh --build-only first')
    with TemporaryDirectory(prefix='chatx-tests-') as folder, ThreadingHTTPServer(('127.0.0.1', 0), Mock) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        jobs = [
            ('regressions', ['Models', 'LocalStore', 'AIClient'], 'test-regressions.swift', [str(server.server_port)]),
            ('transcript', ['Models', 'ChatTranscript'], 'test-transcript.swift', [PAGE, Path(folder) / 'test.png']),
            ('search', ['Models', 'ChatTranscript'], 'test-web-search-transcript.swift', [PAGE]),
            ('paste', ['ClipboardKeyPaste'], 'clipboard-paste-smoke/main.swift', []),
            ('attachments', ['ClipboardAttachmentReader', 'ComposerTextView', 'ComposerImagePreview'], 'clipboard-attachment-smoke/main.swift', []),
        ]

        def run(job):
            name, files, script, args = job
            binary = Path(folder) / name
            flags = [] if name == 'paste' else ['-parse-as-library']
            if name == 'regressions':
                flags += ['-O', '-whole-module-optimization']
            sources = [ROOT / 'Sources/ChatX' / (x + '.swift') for x in files]
            subprocess.run(['swiftc', *flags, *sources, ROOT / 'scripts' / script, '-o', binary], check=True)
            subprocess.run([binary, *args], timeout=100, check=True)

        try:
            with ThreadPoolExecutor(max_workers=3) as pool:
                list(pool.map(run, jobs))
        finally:
            server.shutdown()


if __name__ == '__main__':
    main()
