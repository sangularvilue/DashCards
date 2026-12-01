import { useEffect, useState } from 'preact/hooks';
import { cardSvg, CARD_SIZES, type CardSize } from '../card-layout';
import { MAX_CARD } from '../codes';
import { loadStore, useData } from '../store';

export function PrintPage(props: { params: URLSearchParams }) {
  const [ready, setReady] = useState(false);
  const data = useData();
  useEffect(() => {
    document.title = 'DashCards — print cards';
    loadStore().then(() => setReady(true));
  }, []);
  const size: CardSize = props.params.get('size') === 'large' ? 'large' : 'standard';
  const spec = CARD_SIZES[size];
  const classId = props.params.get('class');
  const count = Math.min(MAX_CARD, Math.max(1, Number(props.params.get('count') ?? 30)));
  const cls = classId ? data.classes.find((c) => c.id === classId) : null;
  const cards: { n: number; label: string }[] = cls
    ? cls.students.slice().sort((a, b) => a.card - b.card).map((s) => ({ n: s.card, label: `${s.card} · ${s.name}` }))
    : Array.from({ length: count }, (_, i) => ({ n: i + 1, label: String(i + 1) }));
  if (classId && !ready) return <div class="print-bar">Loading…</div>;
  return (
    <div class="cards-sheet">
      <style>{`@media print { @page { size: letter; margin: 0.25in; } }`}</style>
      <div class="print-bar stack">
        <div class="row spread">
          <strong>
            {cards.length} card{cards.length === 1 ? '' : 's'} · {spec.label} {cls ? `· ${cls.name}` : ''}
          </strong>
          <button class="btn primary" onClick={() => window.print()}>
            Print
          </button>
        </div>
        <p class="small muted" style={{ margin: 0 }}>
          Print at 100% (not "fit to page") on matte card stock. Don't laminate: glare stops the camera reading cards. Cut along the dashed lines.
        </p>
      </div>
      <div class={size === 'large' ? 'lg' : 'std'}>
        {cards.map((c) => (
          <div
            class="print-card"
            style={{ width: `${spec.inches}in`, height: `${spec.inches}in` }}
            dangerouslySetInnerHTML={{ __html: cardSvg(c.n, { cardCm: spec.cm, label: c.label, size: '100%' }) }}
          />
        ))}
      </div>
    </div>
  );
}
