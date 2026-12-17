// DOM çizici testleri için küçük ama gerçek davranışlı sahte DOM (bağımlılık eklemeden).
// Yalnız çizicinin kullandığı API'ler uygulanır; `innerHTML` bilinçli olarak desteklenmez (kullanılırsa hata fırlatır).

type Listener = (event: FakeEvent) => void;

export class FakeEvent {
  defaultPrevented = false;
  target: FakeElement | null = null;
  readonly type: string;
  readonly key: string;
  readonly shiftKey: boolean;
  constructor(type: string, init: { key?: string; shiftKey?: boolean } = {}) {
    this.type = type;
    this.key = init.key ?? '';
    this.shiftKey = init.shiftKey ?? false;
  }
  preventDefault(): void {
    this.defaultPrevented = true;
  }
}

class FakeStyle {
  private readonly values = new Map<string, string>();
  setProperty(name: string, value: string): void {
    this.values.set(name, value);
  }
  getPropertyValue(name: string): string {
    return this.values.get(name) ?? '';
  }
}

export class FakeElement {
  readonly tagName: string;
  readonly children: FakeElement[] = [];
  parentNode: FakeElement | null = null;
  readonly style = new FakeStyle();
  private readonly attributes = new Map<string, string>();
  private readonly listeners = new Map<string, Set<Listener>>();
  private ownText = '';
  readonly ownerDocument: FakeDocument;

  constructor(tag: string, ownerDocument: FakeDocument) {
    this.tagName = tag.toUpperCase();
    this.ownerDocument = ownerDocument;
  }

  setAttribute(name: string, value: string): void {
    this.attributes.set(name, String(value));
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  hasAttribute(name: string): boolean {
    return this.attributes.has(name);
  }
  removeAttribute(name: string): void {
    this.attributes.delete(name);
  }

  appendChild(child: FakeElement): FakeElement {
    child.parentNode?.removeChild(child);
    this.children.push(child);
    child.parentNode = this;
    return child;
  }
  insertBefore(child: FakeElement, reference: FakeElement | null): FakeElement {
    if (reference === null) return this.appendChild(child);
    child.parentNode?.removeChild(child);
    const index = this.children.indexOf(reference);
    if (index < 0) throw new Error('reference bu öğenin çocuğu değil');
    this.children.splice(index, 0, child);
    child.parentNode = this;
    return child;
  }
  removeChild(child: FakeElement): FakeElement {
    const index = this.children.indexOf(child);
    if (index < 0) throw new Error('çocuk bulunamadı');
    this.children.splice(index, 1);
    child.parentNode = null;
    return child;
  }

  get firstChild(): FakeElement | null {
    return this.children[0] ?? null;
  }

  get textContent(): string {
    return this.ownText + this.children.map((child) => child.textContent).join('');
  }
  set textContent(value: string) {
    for (const child of [...this.children]) this.removeChild(child);
    this.ownText = String(value ?? '');
  }

  set innerHTML(_value: string) {
    throw new Error('innerHTML kullanılmamalı');
  }

  addEventListener(type: string, listener: Listener): void {
    if (!this.listeners.has(type)) this.listeners.set(type, new Set());
    this.listeners.get(type)!.add(listener);
  }
  removeEventListener(type: string, listener: Listener): void {
    this.listeners.get(type)?.delete(listener);
  }
  listenerCount(): number {
    let count = 0;
    for (const set of this.listeners.values()) count += set.size;
    return count;
  }

  /** Olayı bu öğeden köke doğru kabarcıklandırır. */
  dispatch(event: FakeEvent): FakeEvent {
    event.target = this;
    for (let node: FakeElement | null = this; node; node = node.parentNode) {
      for (const listener of [...(node.listeners.get(event.type) ?? [])]) listener(event);
    }
    return event;
  }
  click(): void {
    this.dispatch(new FakeEvent('click'));
  }
  keydown(key: string, shiftKey = false): FakeEvent {
    return this.dispatch(new FakeEvent('keydown', { key, shiftKey }));
  }
  focus(): void {
    this.ownerDocument.activeElement = this;
  }

  /** Yalnız `etiket`, `.sınıf`, `[öznitelik]` ve `etiket[öznitelik]` seçicileri (virgülle ayrılmış). */
  querySelectorAll(selector: string): FakeElement[] {
    const parts = selector.split(',').map((part) => /^([a-z]*)(?:\.([\w-]+))?(?:\[([\w-]+)\])?$/.exec(part.trim()));
    if (parts.includes(null)) throw new Error('desteklenmeyen seçici: ' + selector);
    return this.findAll((element) =>
      parts.some(
        (part) =>
          (!part![1] || element.tagName === part![1].toUpperCase()) &&
          (!part![2] || (element.getAttribute('class') ?? '').split(/\s+/).includes(part![2])) &&
          (!part![3] || element.hasAttribute(part![3])),
      ),
    );
  }
  querySelector(selector: string): FakeElement | null {
    return this.querySelectorAll(selector)[0] ?? null;
  }
  /** Belge sırasına göre 2 (önce) ya da 4 (sonra). */
  compareDocumentPosition(other: FakeElement): number {
    let top: FakeElement = this;
    while (top.parentNode) top = top.parentNode;
    const order = [top, ...top.findAll(() => true)];
    return order.indexOf(other) < order.indexOf(this) ? 2 : 4;
  }

  /** Alt ağaçta koşula uyan bütün öğeler (kendisi dahil değil). */
  findAll(predicate: (element: FakeElement) => boolean): FakeElement[] {
    const result: FakeElement[] = [];
    const walk = (node: FakeElement) => {
      for (const child of node.children) {
        if (predicate(child)) result.push(child);
        walk(child);
      }
    };
    walk(this);
    return result;
  }
  find(predicate: (element: FakeElement) => boolean): FakeElement | undefined {
    return this.findAll(predicate)[0];
  }
  byClass(name: string): FakeElement[] {
    return this.findAll((element) => (element.getAttribute('class') ?? '').split(/\s+/).includes(name));
  }
  byRole(role: string): FakeElement[] {
    return this.findAll((element) => element.getAttribute('role') === role);
  }
  byTag(tag: string): FakeElement[] {
    return this.findAll((element) => element.tagName === tag.toUpperCase());
  }
}

/** `prefers-color-scheme` sorgusunu taklit eder; `set` ile değiştirilince `change` dinleyicileri çağrılır. */
export class FakeMediaQueryList {
  private readonly listeners = new Set<() => void>();
  readonly media: string;
  matches: boolean;
  constructor(media: string, matches: boolean) {
    this.media = media;
    this.matches = matches;
  }
  addEventListener(_type: 'change', listener: () => void): void {
    this.listeners.add(listener);
  }
  removeEventListener(_type: 'change', listener: () => void): void {
    this.listeners.delete(listener);
  }
  set(matches: boolean): void {
    this.matches = matches;
    for (const listener of [...this.listeners]) listener();
  }
  get listenerCount(): number {
    return this.listeners.size;
  }
}

export class FakeDocument {
  activeElement: FakeElement | null = null;
  readonly body: FakeElement;
  readonly darkQuery: FakeMediaQueryList;
  readonly defaultView: { matchMedia: (query: string) => FakeMediaQueryList; navigator: { languages: string[]; language: string } };

  constructor(options: { dark?: boolean; languages?: string[] } = {}) {
    this.darkQuery = new FakeMediaQueryList('(prefers-color-scheme: dark)', options.dark ?? false);
    this.body = this.createElement('body');
    const languages = options.languages ?? ['tr-TR'];
    this.defaultView = {
      matchMedia: () => this.darkQuery,
      navigator: { languages, language: languages[0] ?? '' },
    };
  }

  createElement(tag: string): FakeElement {
    return new FakeElement(tag, this);
  }
}

/** Testte kullanılacak kapsayıcı; çiziciye `HTMLElement` olarak verilir. */
export function createContainer(options: { dark?: boolean; languages?: string[] } = {}) {
  const document = new FakeDocument(options);
  const container = document.createElement('div');
  return { document, container, element: container as unknown as HTMLElement };
}
