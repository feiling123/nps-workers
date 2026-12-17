// relay-v1 frame codec, shared by the room, the entry worker and the tests.
// Binary layout: [streamID u32 big-endian][flags u8][length u16 big-endian]
// [payload <= 64KiB]. A frame carries exactly one flag: 0x01 DATA, 0x02 OPEN,
// 0x04 CLOSE, 0x08 RESET, 0x10 HEARTBEAT, 0x20 ACK. HEARTBEAT frames use
// streamID 0 with an empty payload.
export const FLAGS = {DATA: 0x01, OPEN: 0x02, CLOSE: 0x04, RESET: 0x08, HEARTBEAT: 0x10, ACK: 0x20};
const FLAG_VALUES = new Set(Object.values(FLAGS));
const HEADER_SIZE = 7;
const MAX_PAYLOAD = 0xffff;  // the u16 length field bounds the payload below 64KiB

export function encodeFrame(streamID, flags, payload = new Uint8Array(0)) {
  if (!Number.isInteger(streamID) || streamID < 0 || streamID > 0xffffffff) throw new Error('streamID out of range');
  if (!FLAG_VALUES.has(flags)) throw new Error('unknown flags');
  if (!(payload instanceof Uint8Array)) payload = new Uint8Array(payload ?? []);
  if (payload.length > MAX_PAYLOAD) throw new Error('payload too large');
  const frame = new Uint8Array(HEADER_SIZE + payload.length);
  frame[0] = streamID >>> 24 & 0xff;
  frame[1] = streamID >>> 16 & 0xff;
  frame[2] = streamID >>> 8 & 0xff;
  frame[3] = streamID & 0xff;
  frame[4] = flags;
  frame[5] = payload.length >>> 8 & 0xff;
  frame[6] = payload.length & 0xff;
  frame.set(payload, HEADER_SIZE);
  return frame;
}

export function decodeFrame(data) {
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
  if (bytes.length < HEADER_SIZE) throw new Error('truncated header');
  if (!FLAG_VALUES.has(bytes[4])) throw new Error('unknown flags');
  const length = bytes[5] << 8 | bytes[6];
  if (bytes.length !== HEADER_SIZE + length) throw new Error('length mismatch');
  const streamID = (bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3]) >>> 0;
  return {streamID, flags: bytes[4], payload: bytes.slice(HEADER_SIZE)};
}
