// Read only the Cloudflare ingress request. Never accept NPC-provided network
// fields, forwarding lists, or a Mac's address as a substitute.
export const networkHeader = 'X-NPS-Device-Network';
const internalHeader = 'X-NPS-Edge-Network';

function ipAddress(value) {
  if (!value || value.length > 45) return null;
  if (value.includes(':')) {
    if (!/^[0-9a-f:.]+$/i.test(value)) return null;
    try { return new URL('https://[' + value + ']/').hostname.slice(1, -1); }
    catch { return null; }
  }
  const parts = value.split('.');
  return parts.length === 4 && parts.every(p => /^(0|[1-9]\d{0,2})$/.test(p) && Number(p) <= 255)
    ? value : null;
}

function label(value, limit) {
  if (typeof value !== 'string' || /[\p{Cc}\u202a-\u202e\u2066-\u2069]/u.test(value)) return;
  const text = value.trim();
  if (text && [...text].length <= limit) return text;
}

export function ingressNetwork(request) {
  let ip = ipAddress(request.headers.get('CF-Connecting-IP'));
  if (!ip) return null;
  // Pseudo IPv4 in overwrite mode uses a Class E address.
  if (!ip.includes(':') && Number(ip.split('.')[0]) >= 240) {
    ip = ipAddress(request.headers.get('CF-Connecting-IPv6'));
    if (!ip?.includes(':')) return null;
  }
  const {country, region, city, asOrganization, asn} = request.cf ?? {};
  return {
    ip,
    country: typeof country === 'string' && /^[A-Z]{2}$/.test(country) && country !== 'XX' ? country : undefined,
    region: label(region, 128), city: label(city, 128),
    organization: label(asOrganization, 256),
    asn: Number.isInteger(asn) && asn > 0 && asn <= 0xffffffff ? asn : undefined,
  };
}

// Overwrite any client-supplied header before forwarding to the private room.
// Encode Unicode place names as ASCII. Do not forward the full cf object as data.
export function withIngressNetwork(forwarded, original) {
  const request = new Request(forwarded);
  request.headers.set(internalHeader, encodeURIComponent(JSON.stringify(ingressNetwork(original))));
  return request;
}

export function roomNetwork(request) {
  const value = request.headers.get(internalHeader);
  return value ? JSON.parse(decodeURIComponent(value)) : null;
}
