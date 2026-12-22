// Pure logic of the __NAME__ extension: no Pi imports, so `node --test` can
// run it directly.

export function greeting(name: string): string {
  return `Hello, ${name.trim() || "world"}!`;
}

export function isRisky(command: string): boolean {
  return /\brm\s+-[a-z]*r[a-z]*f?\s+\/(\s|$)/.test(command);
}
