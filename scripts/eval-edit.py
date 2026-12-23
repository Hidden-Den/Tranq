#!/usr/bin/env python3
"""Замер правки выделенного: 30 команд на выдуманных текстах и время на длинных выделениях.

Запуск: scripts/eval-edit.py модель.gguf [--server путь/к/llama-server] [--out отчёт.md] [--long]
Автопроверка ловит потерянные факты и невыполненные команды, но смысл ответа читает человек.
"""
import argparse, concurrent.futures as cf, json, os, pathlib, re, socket, subprocess, sys, time, urllib.request, uuid

HERE = pathlib.Path(__file__).parent
SLOTS = 4  # только качество; время меряется отдельно, по одному запросу


def ask(port, key, system, user):
    body = {"messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "temperature": 0, "max_tokens": 2048, "chat_template_kwargs": {"enable_thinking": False}}
    req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "Authorization": f"Bearer {key}"})
    start = time.time()
    reply = json.load(urllib.request.urlopen(req, timeout=60))
    choice = reply["choices"][0]
    return choice["message"]["content"].strip(), time.time() - start, reply["usage"]["completion_tokens"], choice["finish_reason"]


def problems(case, source, out):
    bad = [f"нет «{p}»" for p in case.get("keep", []) if not re.search(p, out, re.I)]
    bad += [f"осталось «{p}»" for p in case.get("drop", []) if re.search(p, out, re.I)]
    if "shorter" in case and len(out) > len(source) * case["shorter"]:
        bad.append(f"длина {len(out)} из {len(source)}")
    if "lines" in case and len([l for l in out.splitlines() if l.strip()]) < case["lines"]:
        bad.append("мало строк")
    if "once" in case and len(re.findall(case["once"], out)) > 1:
        bad.append("исходный текст повторён")
    if case.get("latin") and re.search("[а-яё]", out, re.I):
        bad.append("осталась кириллица")
    if re.search(r"</?(text|command)>", out):
        bad.append("тег в ответе")
    return bad


def measure(path, cases, texts, port, key, long):
    system, _, template = pathlib.Path(path).read_text().partition("\n---\n")
    system, template = system.strip(), template.strip() or "<command>{command}</command>\n<text>{text}</text>"

    def request(command, text):
        return ask(port, key, system, template.replace("{command}", command).replace("{text}", text))

    lines, passed, control = [], 0, 0
    with cf.ThreadPoolExecutor(SLOTS) as pool:
        for case, reply in zip(cases, pool.map(lambda c: request(c["command"], texts[c["text"]]), cases)):
            bad = problems(case, texts[case["text"]], reply[0])
            if case.get("control"): control += not bad
            else: passed += not bad
            lines.append(f"## {case['id']}. {case['command']} · {case['text']} · {'ок' if not bad else '; '.join(bad)}\n\n{reply[0]}\n")
    total = sum(not c.get("control") for c in cases)
    head = f"# {pathlib.Path(path).name}: {passed} из {total}, контрольные {control} из {len(cases) - total}\n"
    if long:
        head += "\n| Знаков | Команда | Секунд | Токенов | Конец | Длина ответа |\n| --- | --- | --- | --- | --- | --- |\n"
        unit = " ".join(texts[k] for k in ("letter", "list", "question"))
        for size in (1000, 2500):
            src = " ".join(f"Часть {i}. {unit}" for i in range(1, 12))[:size].rsplit(" ", 1)[0]
            for command in ("исправь ошибки", "переведи на английский"):
                out, sec, tokens, end = request(command, src)
                head += f"| {len(src)} | {command} | {sec:.1f} | {tokens} | {end} | {len(out)} |\n"
    return head + "\n" + "\n".join(lines) + "\n"


def main():
    args = argparse.ArgumentParser()
    args.add_argument("model")
    args.add_argument("--server", default="/Applications/Tranq.app/Contents/Resources/llama/llama-server")
    args.add_argument("--prompt", nargs="+", default=[str(HERE / "eval-edit-prompt.txt")], help="после строки --- идёт шаблон запроса")
    args.add_argument("--out")
    args.add_argument("--long", action="store_true", help="ещё замерить время на длинных текстах")
    a = args.parse_args()
    texts = json.loads((HERE / "eval-edit-texts.json").read_text())
    cases = [json.loads(l) for l in (HERE / "eval-edit.jsonl").read_text().splitlines() if l.strip()]
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    key = str(uuid.uuid4())
    server = subprocess.Popen([a.server, "-m", a.model, "--host", "127.0.0.1", "--port", str(port), "-ngl", "99",
                               "-c", str(4096 * SLOTS), "--parallel", str(SLOTS), "--jinja", "--no-webui"],
                              env={**os.environ, "LLAMA_API_KEY": key}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(300):
            if server.poll() is not None: sys.exit("llama-server завершился")
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1); break
            except OSError: time.sleep(0.1)
        else: sys.exit("llama-server не поднялся за 30 с")

        report = "".join(measure(p, cases, texts, port, key, a.long) for p in a.prompt)
        if a.out: pathlib.Path(a.out).write_text(report)
        print(report)
    finally:
        server.terminate(); server.wait(10)


main()
