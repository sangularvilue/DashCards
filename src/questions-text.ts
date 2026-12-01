// Plain-text format for pasting questions in (and copying them out):
//
//   What is the capital of France?
//   Berlin
//   *Paris
//   Madrid
//   tags: geography, europe
//
// Questions are separated by a blank line. A leading * marks the right answer
// (leave it out for opinion questions). 2 to 4 answers per question.
import { uid, type Question } from './model';

export interface ParseResult {
  questions: Question[];
  problems: string[];
}

export function parseQuestions(text: string): ParseResult {
  const blocks = text
    .replace(/\r/g, '')
    .split(/\n\s*\n/)
    .map((b) => b.split('\n').map((l) => l.trim()).filter(Boolean))
    .filter((b) => b.length);
  const questions: Question[] = [];
  const problems: string[] = [];
  blocks.forEach((lines, k) => {
    let tags: string[] = [];
    const rest = lines.filter((l) => {
      const m = l.match(/^tags?\s*:\s*(.*)$/i);
      if (m) tags = m[1].split(',').map((t) => t.trim()).filter(Boolean);
      return !m;
    });
    const [text, ...opts] = rest;
    let correct: number | null = null;
    const options = opts.map((o, i) => {
      const clean = o.replace(/^[A-Da-d][).:]\s+/, '');
      if (clean.startsWith('*')) {
        correct = i;
        return clean.slice(1).trim();
      }
      return clean;
    });
    if (options.length < 2 || options.length > 4) {
      problems.push(`Question ${k + 1} ("${(text ?? '').slice(0, 40)}") needs 2 to 4 answers; it has ${options.length}.`);
      return;
    }
    questions.push({ id: uid(), text, options, correct, tags });
  });
  return { questions, problems };
}

export function questionsToText(qs: Question[]): string {
  return qs
    .map((q) =>
      [q.text, ...q.options.map((o, i) => (i === q.correct ? `*${o}` : o)), ...(q.tags.length ? [`tags: ${q.tags.join(', ')}`] : [])].join('\n'),
    )
    .join('\n\n');
}
