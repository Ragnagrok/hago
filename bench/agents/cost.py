# What an agent's run cost, from the transcript that Claude Code keeps of it:
#   python3 cost.py RUN.jsonl...
# The cost is in tokens of input: one written to the cache counts 1.25, one
# read from it 0.1, and one of output 5, which is how they are priced.
import json, sys

KINDS = ('input_tokens', 'cache_creation_input_tokens', 'cache_read_input_tokens', 'output_tokens')
for path in sys.argv[1:]:
    turns = {}
    for line in open(path):
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        message = entry.get('message') or {}
        if entry.get('type') == 'assistant' and message.get('usage'):
            turns[message['id']] = [message['usage'].get(k) or 0 for k in KINDS]
    new, written, read, out = (sum(column) for column in zip(*turns.values()))
    last = sum(list(turns.values())[-1])
    print(f'{path}: {len(turns)} turns, {last} tokens of context at the end, {out} written, '
          f'cost {round(new * 1.25 + written * 1.25 + read * 0.1 + out * 5)}')
