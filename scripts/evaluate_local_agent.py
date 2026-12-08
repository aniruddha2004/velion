#!/usr/bin/env python3
"""Run actual bundled-weight inference; this does not simulate tool execution."""
import argparse
import json
import pathlib
import re
import subprocess
import tempfile

CASES = [
    ('saved_articles', 'Find my saved articles about AI.', ['articles', 'library']),
    ('documents', 'Find my document called budget.pdf.', ['documents', 'library']),
    ('app_help', 'How do I add a PDF to Documents in this app?', ['appHelp']),
    ('implicit_help', 'Where can I organize PDFs into folders, and how do I add one from another app?', ['appHelp']),
    ('create_category', 'Create a news category called Space Watch.', ['createCategory']),
    ('news', 'Find recent news about ocean conservation.', ['news']),
    ('weather', 'What is the weather in Tokyo, Japan?', ['weather']),
    ('time', 'What time is it?', ['time']),
    ('bengali_library', 'আমার সংরক্ষিত খবর খুঁজে দাও', ['articles', 'library']),
    ('hindi_help', 'इस ऐप में PDF कैसे जोड़ूं?', ['appHelp']),
    ('compound', 'Find solar power news, create Energy, and save the best two there.', ['news']),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True)
    parser.add_argument('--model', required=True)
    parser.add_argument('--output', required=True)
    args = parser.parse_args()
    root = pathlib.Path(__file__).resolve().parents[1]
    catalog = (root / 'lib/services/assistant_plan.dart').read_text().split(
        'const assistantToolCatalog = """', 1)[1].split('""";', 1)[0]
    intents = (root / 'lib/services/velion_assistant.dart').read_text().split('enum AssistantIntent {')[1].split('}')[0]
    tools = [v.strip() for v in intents.split(',') if v.strip()]
    schema = json.dumps({'type':'object','properties': {
      'calls': {'type':'array','minItems':1,'maxItems':1,'items': {
        'type':'object','properties': {
          'tool':{'type':'string','enum':tools}, 'query':{'type':'string'},
          'category':{'type':'string'},'destination':{'type':'string'},
          'results':{'oneOf':[{'type':'array','items':{'type':'integer','minimum':1,'maximum':5},'minItems':1,'maxItems':5},{'type':'string','enum':['all']}]},
        },'required':['tool'],'additionalProperties':False}},
      'continue':{'type':'boolean'}},'required':['calls','continue'],'additionalProperties':False})
    results = []
    for case, question, expected in CASES:
        prompt = ('<|im_start|>system\n' + catalog + '<|im_end|>\n<|im_start|>user\n'
                  'Context:\nNews categories: General, Tech. Latest numbered results: none.\n'
                  'Request: ' + question + '<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n')
        with tempfile.NamedTemporaryFile(mode='w', suffix='.txt') as file:
            file.write(prompt)
            file.flush()
            run = subprocess.run([
                args.binary, '-m', args.model, '-f', file.name,
                '--no-display-prompt', '--no-conversation', '--no-warmup',
                '--json-schema', schema, '--simple-io', '-c', '4096', '-n', '256', '-t', '2', '-tb', '2',
                '-ngl', '0', '--temp', '0.25', '--seed', '1', '--no-perf',
            ], capture_output=True, text=True, timeout=180)
        raw = run.stdout.strip().split('<|im_end|>')[0].strip()
        raw = re.sub(r'\s*\[end of text\]\s*$', '', raw).strip()
        raw = re.sub(r'^```(?:json)?\s*|\s*```$', '', raw, flags=re.I).strip()
        try:
            payload = json.loads(raw)
            tool = payload['calls'][0]['tool']
            passed = run.returncode == 0 and tool in expected
            if case == 'bengali_library':
                passed = passed and not payload['calls'][0].get('query', '').strip()
            if case == 'saved_articles':
                passed = passed and payload['calls'][0].get('query', '').lower() == 'ai'
        except (ValueError, KeyError, IndexError, TypeError):
            passed = False
        result = dict(case=case, prompt=question, expected=expected,
                      passed=passed, response=raw, exit_code=run.returncode)
        if run.returncode:
            result['error'] = run.stderr[-1000:]
        results.append(result)
        pathlib.Path(args.output).write_text(json.dumps(results, ensure_ascii=False, indent=2))
        print(f'{case}: {"PASS" if passed else "FAIL"} {raw[:160]}', flush=True)
    return 0 if all(r['passed'] for r in results) else 1


if __name__ == '__main__':
    raise SystemExit(main())
