// File events, whole-folder scans, and explicit decisions complete independently.
function pathKey(path: string): string {
  return /^[A-Za-z]:[\\/]|^\\\\/.test(path) ? path.replaceAll("\\", "/").toLowerCase() : path;
}

export class ReviewQueue<T extends { source: string; revision: string; actionable: boolean }> {
  items: T[] = [];
  private clock = 0;
  private touched = new Map<string, number>();
  private active = new Set<number>();

  begin(path?: string): number {
    const ticket = ++this.clock;
    this.active.add(ticket);
    if (path) this.touched.set(pathKey(path), ticket);
    return ticket;
  }

  end(ticket: number): void {
    this.active.delete(ticket);
    if (!this.active.size) this.touched.clear();
  }

  private accepts(path: string, ticket: number): boolean {
    return ticket >= (this.touched.get(pathKey(path)) ?? 0);
  }

  publish(path: string, row: T | null, ticket: number): void {
    const source = row?.source ?? path;
    if (!this.accepts(path, ticket) || !this.accepts(source, ticket)) return;
    this.touched.set(pathKey(source), ticket);
    const index = this.items.findIndex(item => pathKey(item.source) === pathKey(source));
    if (!row?.actionable) {
      if (index >= 0) this.items.splice(index, 1);
    } else if (index < 0) {
      this.items.unshift(row);
    } else if (this.items[index].revision !== row.revision) {
      this.items[index] = row;
    }
  }

  scan(rows: T[], ticket: number): void {
    // A capped scan cannot establish that an omitted pending file disappeared.
    // Merge only paths this scan actually examined in their newest-first order.
    for (const row of [...rows].reverse()) this.publish(row.source, row, ticket);
  }

  handled(path: string, revision: string): void {
    if (this.active.size) this.touched.set(pathKey(path), ++this.clock);
    this.items = this.items.filter(row => pathKey(row.source) !== pathKey(path) || row.revision !== revision);
  }
}
