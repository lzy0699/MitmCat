package main

import (
	"bytes"
	"compress/flate"
	"compress/gzip"
	"compress/zlib"
	"encoding/base64"
	"encoding/json"
	"io"
	"mime"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/andybalholm/brotli"
	"golang.org/x/text/encoding"
	"golang.org/x/text/encoding/htmlindex"
	xunicode "golang.org/x/text/encoding/unicode"
)

type Capture struct {
	ID          int64               `json:"id"`
	Time        string              `json:"time"`
	Method      string              `json:"method"`
	Scheme      string              `json:"scheme"`
	Host        string              `json:"host"`
	Path        string              `json:"path"`
	Status      int                 `json:"status"`
	DurationMS  int64               `json:"durationMs"`
	ReqSize     int64               `json:"reqSize"`
	RespSize    int64               `json:"respSize"`
	ReqHeaders  map[string][]string `json:"reqHeaders"`
	RespHeaders map[string][]string `json:"respHeaders"`
	ReqPreview  string              `json:"reqPreview"`
	RespPreview string              `json:"respPreview"`
	// RespBodyBase64 holds the raw (decompressed) response bytes for
	// media/binary responses, capped at maxRespBodyBytes, so the app can
	// preview images/video/audio and save the file. Empty for text
	// responses and for captures recorded before this field existed.
	RespBodyBase64 string `json:"respBodyBase64,omitempty"`
	// RespBodyTruncated is true when RespBodyBase64 is only a prefix of
	// the full body (over the cap, or evicted to bound extension memory).
	RespBodyTruncated bool   `json:"respBodyTruncated,omitempty"`
	Error             string `json:"error,omitempty"`
}

type captureStore struct {
	mu     sync.Mutex
	items  []Capture
	next   int64
	max    int
	paused atomic.Bool
}

// setPaused toggles capture recording. Traffic keeps flowing through the
// proxy either way; while paused, completed requests are simply not
// recorded, so no new captures (and no session entries) appear.
func (s *captureStore) setPaused(paused bool) {
	s.paused.Store(paused)
}

func (s *captureStore) isPaused() bool {
	return s.paused.Load()
}

func newCaptureStore(max int) *captureStore {
	return &captureStore{max: max}
}

func (s *captureStore) add(c Capture) {
	if s.paused.Load() {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.next++
	c.ID = s.next
	if c.Time == "" {
		c.Time = time.Now().UTC().Format(time.RFC3339Nano)
	}
	if c.ReqHeaders == nil {
		c.ReqHeaders = map[string][]string{}
	}
	if c.RespHeaders == nil {
		c.RespHeaders = map[string][]string{}
	}
	s.items = append(s.items, c)
	s.evictRespBodiesLocked()
	if len(s.items) > s.max {
		// Copy into a fresh slice so evicted captures are eligible for GC.
		trimmed := make([]Capture, s.max)
		copy(trimmed, s.items[len(s.items)-s.max:])
		s.items = trimmed
	}
}

// maxStoredRespBodyChars bounds the total Base64 response-body data kept
// in the extension (~7.5 MiB of raw bytes). The Network Extension has a
// tight Jetsam limit, so when the budget is exceeded the oldest stored
// bodies are dropped first; the capture records themselves stay.
const maxStoredRespBodyChars = 10 << 20

func (s *captureStore) evictRespBodiesLocked() {
	total := 0
	for i := range s.items {
		total += len(s.items[i].RespBodyBase64)
	}
	for i := range s.items {
		if total <= maxStoredRespBodyChars {
			return
		}
		if s.items[i].RespBodyBase64 == "" {
			continue
		}
		total -= len(s.items[i].RespBodyBase64)
		s.items[i].RespBodyBase64 = ""
		s.items[i].RespBodyTruncated = true
	}
}

func (s *captureStore) snapshot() []Capture {
	return s.snapshotSince(0)
}

func (s *captureStore) snapshotSince(afterID int64) []Capture {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.items) == 0 || s.next <= afterID {
		return []Capture{}
	}
	out := make([]Capture, 0, len(s.items))
	for i := len(s.items) - 1; i >= 0; i-- {
		if s.items[i].ID <= afterID {
			break
		}
		out = append(out, s.items[i])
	}
	return out
}

func (s *captureStore) clear() {
	s.mu.Lock()
	s.items = nil
	s.mu.Unlock()
}

var captures = newCaptureStore(200)

func capturesJSON() string {
	return capturesSinceJSON(0)
}

func capturesSinceJSON(afterID int64) string {
	items := captures.snapshotSince(afterID)
	if len(items) == 0 {
		return "[]"
	}
	data, err := json.Marshal(items)
	if err != nil {
		return "[]"
	}
	return string(data)
}

const maxPreviewBytes = 16 * 1024

// makePreviewWithEncoding decompresses a copy of the captured bytes for
// display when Content-Encoding is br/gzip/deflate, then decodes the text
// using the charset from Content-Type (see decodePreviewText). The bytes
// forwarded to the client are untouched; on any decompression failure it
// falls back to the raw preview.
func makePreviewWithEncoding(data []byte, totalLen int64, contentEncoding, contentType string) string {
	contentEncoding = strings.TrimSpace(strings.ToLower(contentEncoding))
	if contentEncoding == "" || contentEncoding == "identity" || len(data) == 0 {
		return makePreview(data, totalLen, contentType)
	}
	// Encodings are listed in the order they were applied, so undo reversed.
	parts := strings.Split(contentEncoding, ",")
	decoded := data
	for i := len(parts) - 1; i >= 0; i-- {
		out, ok := decodePreview(decoded, strings.TrimSpace(parts[i]), maxPreviewBytes)
		if !ok {
			return makePreview(data, totalLen, contentType)
		}
		decoded = out
	}
	return makePreview(decoded, int64(len(decoded)), contentType)
}

func decodePreview(data []byte, encoding string, limit int) ([]byte, bool) {
	var r io.Reader
	switch encoding {
	case "br":
		r = brotli.NewReader(bytes.NewReader(data))
	case "gzip", "x-gzip":
		gz, err := gzip.NewReader(bytes.NewReader(data))
		if err != nil {
			return nil, false
		}
		defer gz.Close()
		r = gz
	case "deflate":
		// HTTP deflate is zlib-wrapped in theory, raw flate in practice.
		if zr, err := zlib.NewReader(bytes.NewReader(data)); err == nil {
			defer zr.Close()
			r = zr
		} else {
			fr := flate.NewReader(bytes.NewReader(data))
			defer fr.Close()
			r = fr
		}
	case "identity", "":
		return data, true
	default:
		return nil, false
	}
	// The captured buffer may be a truncated prefix of the compressed
	// stream; keep whatever decoded successfully.
	out, _ := io.ReadAll(io.LimitReader(r, int64(limit)+1))
	if len(out) == 0 {
		return nil, false
	}
	return out, true
}

func makePreview(data []byte, totalLen int64, contentType string) string {
	if len(data) == 0 {
		return ""
	}
	fullLen := int(totalLen)
	if fullLen < len(data) {
		fullLen = len(data)
	}
	if len(data) > maxPreviewBytes {
		data = data[:maxPreviewBytes]
	}
	truncated := fullLen > len(data)
	// UTF-16 text legitimately contains NUL bytes; everything else with a
	// NUL is treated as binary before any charset decoding.
	if !isUTF16(data, charsetLabel(contentType)) && bytes.IndexByte(data, 0) >= 0 {
		limit := len(data)
		if limit > 4096 {
			limit = 4096
		}
		return "[binary " + itoa(fullLen) + " bytes] base64:" + base64.StdEncoding.EncodeToString(data[:limit])
	}
	text := decodePreviewText(data, contentType, truncated)
	if truncated {
		text += "\n...[truncated]"
	}
	return text
}

// charsetLabel extracts the lower-cased charset parameter from a
// Content-Type header value, or "" when absent/unparseable.
func charsetLabel(contentType string) string {
	if contentType == "" {
		return ""
	}
	if _, params, err := mime.ParseMediaType(contentType); err == nil {
		if cs, ok := params["charset"]; ok {
			return strings.ToLower(strings.TrimSpace(cs))
		}
		return ""
	}
	// Malformed header: fall back to a manual scan for charset=.
	lower := strings.ToLower(contentType)
	i := strings.Index(lower, "charset=")
	if i < 0 {
		return ""
	}
	rest := strings.TrimSpace(contentType[i+len("charset="):])
	if j := strings.IndexAny(rest, "; \t"); j >= 0 {
		rest = rest[:j]
	}
	return strings.ToLower(strings.Trim(rest, `"'`))
}

func isUTF16(data []byte, label string) bool {
	switch label {
	case "utf-16", "utf-16le", "utf-16be", "ucs-2", "iso-10646-ucs-2":
		return true
	}
	return bytes.HasPrefix(data, []byte{0xFF, 0xFE}) || bytes.HasPrefix(data, []byte{0xFE, 0xFF})
}

// decodePreviewText converts captured body bytes to display text.
//
//   - A declared non-UTF-8 charset (gb2312/gbk/gb18030, big5, shift_jis,
//     euc-jp, euc-kr, iso-8859-1/windows-1252, utf-16, ...) is honored via
//     the WHATWG label mapping in htmlindex.
//   - UTF-8 (declared or undeclared) that is valid stays as-is.
//   - Undeclared charset, or a utf-8 declaration the bytes don't live up
//     to, falls back to GB18030 when that decodes cleanly to CJK text
//     (many Chinese sites serve GBK JS/HTML with no or wrong charset);
//     otherwise the previous lossy UTF-8 behavior is kept.
//
// When truncated is true the preview was cut at maxPreviewBytes, so a
// trailing replacement char from a split multi-byte sequence is trimmed
// instead of shown.
func decodePreviewText(data []byte, contentType string, truncated bool) string {
	label := charsetLabel(contentType)

	// Byte order marks win when no charset is declared.
	if label == "" {
		switch {
		case bytes.HasPrefix(data, []byte{0xEF, 0xBB, 0xBF}):
			label = "utf-8"
		case bytes.HasPrefix(data, []byte{0xFF, 0xFE}), bytes.HasPrefix(data, []byte{0xFE, 0xFF}):
			label = "utf-16"
		}
	}

	switch label {
	case "", "utf-8", "utf8", "us-ascii", "ascii", "ansi_x3.4-1968":
		if utf8.Valid(data) {
			return strings.TrimPrefix(string(data), "\uFEFF")
		}
		if text, ok := decodeGB18030(data, truncated); ok {
			return text
		}
		text := strings.ToValidUTF8(string(data), "\uFFFD")
		if truncated {
			text = strings.TrimSuffix(text, "\uFFFD")
		}
		return text
	case "utf-16", "utf-16le", "ucs-2", "iso-10646-ucs-2":
		return decodeWith(xunicode.UTF16(xunicode.LittleEndian, xunicode.UseBOM), data, truncated)
	case "utf-16be":
		return decodeWith(xunicode.UTF16(xunicode.BigEndian, xunicode.UseBOM), data, truncated)
	default:
		enc, err := htmlindex.Get(label)
		if err != nil {
			// Unknown label: treat like undeclared.
			return decodePreviewText(data, "", truncated)
		}
		return decodeWith(enc, data, truncated)
	}
}

func decodeWith(enc encoding.Encoding, data []byte, truncated bool) string {
	out, err := enc.NewDecoder().Bytes(data)
	if err != nil && len(out) == 0 {
		return strings.ToValidUTF8(string(data), "\uFFFD")
	}
	text := string(out)
	if truncated {
		// A multi-byte character split by the preview cap decodes to a
		// trailing U+FFFD; drop it rather than showing a bogus �.
		text = strings.TrimSuffix(text, "\uFFFD")
	}
	return text
}

// decodeGB18030 is the undeclared/mislabeled-charset fallback. It only
// adopts the result when it decodes without replacement characters and
// actually contains CJK text, so binary or Latin-1 bodies keep the old
// lossy UTF-8 preview instead of turning into mojibake.
func decodeGB18030(data []byte, truncated bool) (string, bool) {
	enc, err := htmlindex.Get("gb18030")
	if err != nil {
		return "", false
	}
	text := decodeWith(enc, data, truncated)
	if strings.ContainsRune(text, '\uFFFD') {
		return "", false
	}
	for _, r := range text {
		if unicode.Is(unicode.Han, r) || unicode.Is(unicode.Hiragana, r) ||
			unicode.Is(unicode.Katakana, r) || unicode.Is(unicode.Hangul, r) {
			return text, true
		}
	}
	return "", false
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var buf [32]byte
	i := len(buf)
	neg := n < 0
	if neg {
		n = -n
	}
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}

type limitedBuffer struct {
	buf   []byte
	limit int
	total int64
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	b.total += int64(len(p))
	if len(b.buf) < b.limit {
		remain := b.limit - len(b.buf)
		if len(p) > remain {
			b.buf = append(b.buf, p[:remain]...)
		} else {
			b.buf = append(b.buf, p...)
		}
	}
	return len(p), nil
}

// MARK: - Response body bytes for media preview / file saving

// maxRespBodyBytes caps the raw response bytes kept per capture (4 MiB),
// enough for image preview and short media clips without bloating the
// history files or the extension's memory.
const maxRespBodyBytes = 4 << 20

// mimeTypeOf returns the lower-cased media type without parameters.
func mimeTypeOf(contentType string) string {
	if mt, _, err := mime.ParseMediaType(contentType); err == nil {
		return strings.ToLower(mt)
	}
	mt := strings.ToLower(strings.TrimSpace(contentType))
	if i := strings.Index(mt, ";"); i >= 0 {
		mt = strings.TrimSpace(mt[:i])
	}
	return mt
}

// isTextMimeType reports whether the type is normally human-readable text,
// in which case the text preview is enough and raw bytes are not stored.
func isTextMimeType(mt string) bool {
	if strings.HasPrefix(mt, "text/") {
		return true
	}
	switch mt {
	case "application/json", "application/xml", "application/javascript",
		"application/ecmascript", "application/x-javascript",
		"application/x-www-form-urlencoded", "image/svg+xml",
		"application/xhtml+xml", "application/rss+xml", "application/atom+xml":
		return true
	}
	return strings.HasSuffix(mt, "+json") || strings.HasSuffix(mt, "+xml")
}

// shouldBufferRespBody decides, before the body is read, whether to tee it
// into the media buffer. Known media/binary types always buffer; unknown
// types buffer too (the final decision is made from the bytes); declared
// text types only buffer when the whole body is small, so a mislabeled
// image can still be recognized by its magic bytes.
func shouldBufferRespBody(contentType string, contentLength int64) bool {
	mt := mimeTypeOf(contentType)
	if mt == "" || !isTextMimeType(mt) {
		return true
	}
	return contentLength > 0 && contentLength <= maxRespBodyBytes
}

// hasMediaMagic reports whether the bytes start with a known image, media
// or archive signature, regardless of the declared Content-Type.
func hasMediaMagic(data []byte) bool {
	signatures := [][]byte{
		{0x89, 'P', 'N', 'G'},    // PNG
		{0xFF, 0xD8, 0xFF},       // JPEG
		{'G', 'I', 'F', '8'},     // GIF
		{'R', 'I', 'F', 'F'},     // WebP / WAV / AVI container
		{'B', 'M'},               // BMP
		{'I', 'I', 0x2A, 0x00},   // TIFF LE
		{'M', 'M', 0x00, 0x2A},   // TIFF BE
		{0x00, 0x00, 0x01, 0x00}, // ICO
		{'%', 'P', 'D', 'F'},     // PDF
		{'P', 'K', 0x03, 0x04},   // ZIP
		{'I', 'D', '3'},          // MP3 with ID3
		{0xFF, 0xFB},             // MP3 frame
		{'O', 'g', 'g', 'S'},     // Ogg
		{'f', 'L', 'a', 'C'},     // FLAC
		{0x1A, 0x45, 0xDF, 0xA3}, // WebM / Matroska
	}
	for _, sig := range signatures {
		if bytes.HasPrefix(data, sig) {
			return true
		}
	}
	// ISO-BMFF (MP4/MOV/M4A/...): "ftyp" box at offset 4.
	if len(data) >= 8 && string(data[4:8]) == "ftyp" {
		return true
	}
	return false
}

// buildRespBodyBase64 turns the buffered response bytes into the stored
// Base64 payload. Content-Encoding is undone so the app gets the actual
// image/media bytes. Returns ("", false) when the body is plain text and
// the text preview already covers it.
func buildRespBodyBase64(buf []byte, totalLen int64, contentEncoding, contentType string) (string, bool) {
	if len(buf) == 0 {
		return "", false
	}
	data := buf
	truncated := totalLen > int64(len(buf))
	encoding := strings.TrimSpace(strings.ToLower(contentEncoding))
	if encoding != "" && encoding != "identity" {
		parts := strings.Split(encoding, ",")
		decoded := buf
		ok := true
		for i := len(parts) - 1; i >= 0; i-- {
			out, good := decodePreview(decoded, strings.TrimSpace(parts[i]), maxRespBodyBytes)
			if !good {
				ok = false
				break
			}
			decoded = out
		}
		if ok && len(decoded) > 0 {
			data = decoded
			truncated = truncated || len(decoded) > maxRespBodyBytes
			if truncated {
				data = decoded[:maxRespBodyBytes]
			}
		}
		// On decompression failure keep the raw bytes: saving the file
		// still yields exactly what the server sent.
	}

	mt := mimeTypeOf(contentType)
	switch {
	case hasMediaMagic(data):
		// Known binary signature wins over any declared type.
	case mt == "":
		// Undeclared type: store only when the bytes look binary.
		if bytes.IndexByte(data, 0) < 0 {
			return "", false
		}
	case isTextMimeType(mt):
		return "", false
	}
	return base64.StdEncoding.EncodeToString(data), truncated
}
