// Sayfanın üstünde tam ekran katman: arka plan kaydırması kilitlenir, Tab katmanın içinde döner, kapanınca odak geri verilir.

const FOCUSABLE = 'a[href],button,input,select,textarea,[tabindex]';
const PRECEDING = 2;
const FOLLOWING = 4;

export interface Overlay {
  readonly element: HTMLElement;
  open(): void;
  /** Birden çok çağrılabilir. */
  close(): void;
}

/** Katmanı hazırlar; `open` çağrılana kadar sayfaya eklenmez. Stiller CSP için tek tek `setProperty` ile yazılır. */
export function createOverlay(host: HTMLElement, className: string): Overlay {
  const doc = host.ownerDocument;
  const element = doc.createElement('div');
  element.setAttribute('class', className);
  const styles: Record<string, string> = {
    position: 'fixed',
    top: '0',
    right: '0',
    bottom: '0',
    left: '0',
    'z-index': '2147483000',
    'overflow-y': 'auto',
  };
  for (const [name, value] of Object.entries(styles)) element.style.setProperty(name, value);

  const trap = (event: KeyboardEvent) => {
    if (event.key !== 'Tab' || event.defaultPrevented) return;
    const focusable = Array.from(element.querySelectorAll<HTMLElement>(FOCUSABLE)).filter(
      (node) => !node.hasAttribute('disabled') && node.getAttribute('tabindex') !== '-1',
    );
    const current = event.target as HTMLElement;
    const direction = event.shiftKey ? PRECEDING : FOLLOWING;
    if (focusable.some((node) => node !== current && (current.compareDocumentPosition(node) & direction) !== 0)) return;
    event.preventDefault();
    (event.shiftKey ? focusable[focusable.length - 1] : focusable[0])?.focus();
  };
  element.addEventListener('keydown', trap);

  const body = doc.body;
  let previous: { focus: HTMLElement | null; overflow: string } | null = null;
  return {
    element,
    open() {
      if (previous) return;
      previous = { focus: doc.activeElement as HTMLElement | null, overflow: body.style.getPropertyValue('overflow') };
      body.style.setProperty('overflow', 'hidden');
      host.appendChild(element);
    },
    close() {
      if (!previous) return;
      const { focus, overflow } = previous;
      previous = null;
      element.parentNode?.removeChild(element);
      body.style.setProperty('overflow', overflow);
      if (typeof focus?.focus === 'function') focus.focus();
    },
  };
}
