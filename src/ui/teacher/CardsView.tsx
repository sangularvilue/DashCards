import { useState } from 'preact/hooks';
import { useData } from '../../store';
import { cardSvg, CARD_SIZES, type CardSize } from '../../card-layout';
import { MAX_CARD } from '../../codes';

export function CardsView() {
  const data = useData();
  const [classId, setClassId] = useState(data.classes[0]?.id ?? '');
  const [count, setCount] = useState(30);
  const [size, setSize] = useState<CardSize>('standard');
  const url = classId ? `#/print?class=${classId}&size=${size}` : `#/print?count=${count}&size=${size}`;
  return (
    <div class="stack" style={{ maxWidth: '820px' }}>
      <div class="card stack">
        <h1>Print cards</h1>
        <div class="row" style={{ alignItems: 'flex-end', gap: '1.25rem' }}>
          <label class="field">
            Cards for
            <select value={classId} onChange={(e) => setClassId((e.target as HTMLSelectElement).value)}>
              {data.classes.map((c) => (
                <option value={c.id}>
                  {c.name} (with names)
                </option>
              ))}
              <option value="">A numbered set, no names</option>
            </select>
          </label>
          {!classId && (
            <label class="field">
              How many
              <input type="number" min={1} max={MAX_CARD} value={count} onInput={(e) => setCount(Number((e.target as HTMLInputElement).value) || 1)} />
            </label>
          )}
          <label class="field">
            Size
            <select value={size} onChange={(e) => setSize((e.target as HTMLSelectElement).value as CardSize)}>
              {Object.entries(CARD_SIZES).map(([k, v]) => (
                <option value={k}>
                  {v.label}, {v.inches} in
                </option>
              ))}
            </select>
          </label>
          <a class="btn primary" href={url} target="_blank" rel="noopener">
            Open printable page
          </a>
        </div>
        <ul class="small muted" style={{ margin: 0 }}>
          <li>Print at 100% on matte card stock. Don't laminate: glare is the main reason a card isn't read.</li>
          <li>Large cards read about 1.8× farther away. Use them for big rooms or back rows.</li>
          <li>Students turn the card so their answer's letter is on top, then hold it up with the pattern facing the front. Holding it by a corner keeps fingers off the pattern.</li>
          <li>Every class uses cards numbered from 1, so one printed set can serve several classes if students don't keep them.</li>
        </ul>
      </div>
      <div class="row" style={{ gap: '1rem' }}>
        {[1, 2].map((n) => (
          <div style={{ width: '220px', boxShadow: 'var(--shadow)', borderRadius: '6px', overflow: 'hidden', background: '#fff' }} dangerouslySetInnerHTML={{ __html: cardSvg(n, { cardCm: CARD_SIZES[size].cm, label: String(n) }) }} />
        ))}
      </div>
    </div>
  );
}
