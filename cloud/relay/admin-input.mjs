// Validates the admin "name" field: the body must be an object whose only own
// field is "name", a string without control characters whose trimmed value
// holds 1..64 Unicode scalar values. Returns the trimmed name or null.
export function deviceName(body) {
  if (typeof body !== 'object' || body === null || Array.isArray(body)) return null;
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== 'name') return null;
  const raw = body.name;
  if (typeof raw !== 'string' || /[\u0000-\u001f\u007f-\u009f]/.test(raw)) return null;
  const name = raw.trim();
  const points = [...name].map((ch) => ch.codePointAt(0));
  if (points.length < 1 || points.length > 64) return null;
  if (points.some((cp) => cp >= 0xd800 && cp <= 0xdfff)) return null;
  return name;
}
