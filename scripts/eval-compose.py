#!/usr/bin/env python3
"""Замер нового текста по просьбе: 92 выдуманных и 29 контрольных, качество и время ответа.

Группы: base — критерий спеки, mix — рабочие вариации, short и long — крайние длины, edge — самоисправления,
забытое выделение, речь без просьбы, live — по образцу первых живых просьб, ask — вопросы, шаблоны, оговорки, daily — бытовые мелочи, hold — контрольные: при подборе промпта не смотрятся, нужен --hold. `review` в наборе: верного ответа нет, строку оценивает только человек.

Запуск: scripts/eval-compose.py модель.gguf [ещё.gguf …] [--external] [--out отчёт.md]
--external берёт адрес, модель и ключ из настроек Tranq. Ключ нигде не печатается.
Автопроверка ловит вступления, пустые места и потерянные факты, но смысл ответа читает человек.
"""
import argparse, concurrent.futures as cf, json, os, pathlib, re, socket, subprocess, sys, time, urllib.request, uuid

HERE = pathlib.Path(__file__).parent
INTRO = r"^\W*(вот |конечно|держи|готово|sure|here (is|are|'s)|of course|certainly|просьба |(мне )?нужно понять|не могу |я не )"
OUTRO = r"(если (нужно|хочешь|хотите)[^.\n]*(измен|доработ|вариант|уточн|адаптир)|уточни(те)?, |(в просьбе|в запросе) [^.\n]*не указан|напиши(те)?, пожалуйста, (для кого|что|какой)|пришли(те)? (текст|его|сам)|кому (именно )?(адресовано|написать)|let me know if you'd like)"

SLOT = r"(?<![\w\])])\[(?:[а-яё][^\[\],/|\n]*|(?:insert|paste|your)\b[^\[\]\n]*)\](?!\()"
TEMPLATE = r"шаблон|скобк|заглушк|подстав|переменн|пуст\w+ (?:пол|мест)|template|placeholder"


RETRY = "\nПустые места в квадратных скобках запрещены. Чего нет в просьбе, то пропусти или напиши «ниже», например «по теме, которую я назову ниже»."


def ask(base, key, model, system, user):
    body = {"messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "temperature": 0, "max_tokens": 2048}
    body.update({"model": model} if model else {"chat_template_kwargs": {"enable_thinking": False}})
    req = urllib.request.Request(f"{base}/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "Authorization": f"Bearer {key}"})
    start = time.time()
    reply = json.load(urllib.request.urlopen(req, timeout=90))
    return reply["choices"][0]["message"]["content"].strip(), time.time() - start


def compose(base, key, model, system, user, request):
    """Ответ с пустым местом приложение просит написать ещё раз, см. TextComposer.compose."""
    raw, sec = ask(base, key, model, system, user)
    if without_slots(raw, request) == raw: return raw, sec, ""
    again, more = ask(base, key, model, system, user + RETRY)
    return again, sec + more, " · со второго раза"


def without_slots(text, request):
    """То же делает приложение, см. TextComposer.withoutSlots."""
    if re.search(TEMPLATE, request, re.I) or not re.search(SLOT, text, re.I): return text
    kept = re.sub(r"[^.!?\n]*" + SLOT + r"[^.!?\n]*[.!?]*", "", text, flags=re.I).strip()
    return kept or re.sub(r"(?:,?\s+)?" + SLOT, "", text, flags=re.I).strip()


def problems(case, out):
    empty = out.strip(" .«»\"").upper() == "НЕТ ТЕКСТА"
    if case.get("none"): return [] if empty else ["ждали «НЕТ ТЕКСТА»"]
    if empty: return ["отказ на нормальную просьбу"]
    bad = [f"нет «{p}»" for p in case.get("keep", []) if not re.search(p, out, re.I)]
    bad += [f"лишнее «{p}»" for p in case.get("drop", []) if re.search(p, out, re.I)]
    if not out: bad.append("пусто")
    if re.search(INTRO, out, re.I): bad.append("вступление")
    if re.search(OUTRO, out, re.I): bad.append("вопрос или предложение помочь")
    if not case.get("slots") and re.search(r"\[[^\]\n]{2,}\]|<[^>\n]{2,}>|_{3,}", out): bad.append("пустое место или тег")
    if re.search(r"\*\*|^#{1,4} ", out, re.M): bad.append("разметка")
    if len(out) < case.get("min", 0): bad.append(f"длина {len(out)}, ждали от {case['min']}")
    if len(out) > case["max"]: bad.append(f"длина {len(out)} из {case['max']}")
    if len([l for l in out.splitlines() if l.strip()]) < case.get("lines", 0): bad.append("мало строк")
    if case.get("latin") and re.search("[а-яё]", out, re.I): bad.append("кириллица")
    return bad


def measure(name, prompt, cases, base, key, model=None):
    system, _, template = prompt.partition("\n---\n")
    ask(base, key, model, system.strip(), template.strip().replace("{request}", "напиши привет"))  # прогрев
    lines, score, times, size = [], {}, [], 0
    # Своей видеокарте одновременные запросы исказили бы время, провайдеру нет
    with cf.ThreadPoolExecutor(4 if model else 1) as pool:
        replies = list(pool.map(lambda c: compose(base, key, model, system.strip(), template.strip().replace("{request}", c["request"]), c["request"]), cases))
    again = cut = 0
    for case, (raw, sec, mark) in zip(cases, replies):
        out = without_slots(raw, case["request"])
        bad = problems(case, out)
        again += bool(mark)
        if out != raw: mark += " · срезано пустое место"; cut += 1
        if not case.get("review"):
            good, total = score.get(case["set"], (0, 0)); score[case["set"]] = (good + (not bad), total + 1)
        times.append(sec); size += len(out)
        lines.append(f"## {case['id']}. {case['set']} · {case['request'][:140]}{mark} · {sec:.1f} с · {'; '.join(bad) or ('смотреть' if case.get('review') else 'ок')}\n\n{out}\n")
    times.sort()
    head = f"# {name}: {', '.join(f'{k} {g} из {t}' for k, (g, t) in score.items())}, повторов {again}, срезано {cut}, медиана {times[len(times) // 2]:.1f} с, худшее {times[-1]:.1f} с, {size / sum(times):.0f} знаков/с"
    print(head, flush=True)
    return head + "\n\n" + "\n".join(lines) + "\n"


def local(path, server, prompt, cases):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    key = str(uuid.uuid4())
    process = subprocess.Popen([server, "-m", path, "--host", "127.0.0.1", "--port", str(port), "-ngl", "99", "-c", "4096",
                                "--parallel", "1", "--jinja", "--no-webui"], env={**os.environ, "LLAMA_API_KEY": key},
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(900):
            if process.poll() is not None: sys.exit("llama-server завершился")
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1); break
            except OSError: time.sleep(0.1)
        else: sys.exit("llama-server не поднялся")
        return measure(pathlib.Path(path).name, prompt, cases, f"http://127.0.0.1:{port}/v1", key)
    finally:
        process.terminate(); process.wait(10)


def setting(name):
    return subprocess.run(["defaults", "read", "nuter.Tranq", name], capture_output=True, text=True, check=True).stdout.strip()


def main():
    args = argparse.ArgumentParser()
    args.add_argument("model", nargs="*")
    args.add_argument("--external", action="store_true")
    args.add_argument("--server", default="/Applications/Tranq.app/Contents/Resources/llama/llama-server")
    args.add_argument("--prompt", default=str(HERE / "eval-compose-prompt.txt"))
    args.add_argument("--out")
    args.add_argument("--hold", action="store_true", help="ещё и контрольные просьбы")
    a = args.parse_args()
    prompt = pathlib.Path(a.prompt).read_text()
    cases = [json.loads(l) for l in (HERE / "eval-compose.jsonl").read_text().splitlines() if l.strip()]
    cases = [c for c in cases if a.hold or c["set"] != "hold"]
    report = "".join(local(m, a.server, prompt, cases) for m in a.model)
    if a.external:
        model = setting("ai.model")
        report += measure(model, prompt, cases, setting("ai.baseURL").rstrip("/"), setting("keystore.ai.apiKey"), model)
    if a.out: pathlib.Path(a.out).write_text(report)


main()
