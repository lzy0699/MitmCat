package main

import (
	"bytes"
	"compress/gzip"
	"encoding/base64"
	"strings"
	"testing"
)

// gbkWeek is `var Week = ['日','一','二','三','四','五','六'];` in GBK,
// as served by libviobd.com/static/js/player.js. Decoded as UTF-8 it
// showed �/һ/�… in the preview.
const gbkWeek = "var Week = ['\xc8\xd5','\xd2\xbb','\xb6\xfe','\xc8\xfd','\xcb\xc4','\xce\xe5','\xc1\xf9'];"

const utf8Week = "var Week = ['日','一','二','三','四','五','六'];"

func TestPreviewGBKDeclaredCharset(t *testing.T) {
	got := makePreviewWithEncoding([]byte(gbkWeek), int64(len(gbkWeek)), "", "application/javascript; charset=gb2312")
	if got != utf8Week {
		t.Fatalf("gb2312 preview = %q, want %q", got, utf8Week)
	}
}

func TestPreviewGBKNoCharset(t *testing.T) {
	got := makePreviewWithEncoding([]byte(gbkWeek), int64(len(gbkWeek)), "", "application/javascript")
	if got != utf8Week {
		t.Fatalf("undeclared-charset GBK preview = %q, want %q", got, utf8Week)
	}
}

func TestPreviewGBKMislabeledUTF8(t *testing.T) {
	got := makePreviewWithEncoding([]byte(gbkWeek), int64(len(gbkWeek)), "", "application/javascript; charset=utf-8")
	if got != utf8Week {
		t.Fatalf("mislabeled-utf8 GBK preview = %q, want %q", got, utf8Week)
	}
}

func TestPreviewUTF8ChineseUnchanged(t *testing.T) {
	got := makePreviewWithEncoding([]byte(utf8Week), int64(len(utf8Week)), "", "application/javascript")
	if got != utf8Week {
		t.Fatalf("utf-8 preview = %q, want %q", got, utf8Week)
	}
	got = makePreviewWithEncoding([]byte(utf8Week), int64(len(utf8Week)), "", "application/javascript; charset=utf-8")
	if got != utf8Week {
		t.Fatalf("declared utf-8 preview = %q, want %q", got, utf8Week)
	}
}

func TestPreviewASCIIUnchanged(t *testing.T) {
	const body = `{"ok":true,"msg":"hello"}`
	got := makePreviewWithEncoding([]byte(body), int64(len(body)), "", "application/json")
	if got != body {
		t.Fatalf("ascii preview = %q, want %q", got, body)
	}
}

func TestPreviewGzipGBK(t *testing.T) {
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	if _, err := gz.Write([]byte(gbkWeek)); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	got := makePreviewWithEncoding(buf.Bytes(), int64(buf.Len()), "gzip", "application/javascript; charset=gbk")
	if got != utf8Week {
		t.Fatalf("gzip+gbk preview = %q, want %q", got, utf8Week)
	}
}

func TestPreviewUTF16Declared(t *testing.T) {
	// "中文" in UTF-16LE with BOM.
	body := []byte{0xFF, 0xFE, 0x2D, 0x4E, 0x87, 0x65}
	got := makePreviewWithEncoding(body, int64(len(body)), "", "text/plain; charset=utf-16")
	if got != "中文" {
		t.Fatalf("utf-16 preview = %q, want %q", got, "中文")
	}
}

func TestPreviewTruncatedTail(t *testing.T) {
	// GBK 日 (2 bytes) split by the 16KB cap: first byte kept, second cut.
	gbk := append([]byte(strings.Repeat("a", maxPreviewBytes-1)), 0xC8, 0xD5, 'b')
	for _, ct := range []string{"application/javascript; charset=gbk", "application/javascript"} {
		got := makePreviewWithEncoding(gbk, int64(len(gbk)), "", ct)
		if strings.ContainsRune(got, '\uFFFD') {
			t.Fatalf("truncated GBK preview (%s) contains replacement char: ...%q", ct, got[len(got)-32:])
		}
		if !strings.HasSuffix(got, "\n...[truncated]") {
			t.Fatalf("truncated GBK preview (%s) missing marker: ...%q", ct, got[len(got)-32:])
		}
	}
	// UTF-8 日 (3 bytes) split by the cap.
	utf8Body := append([]byte(strings.Repeat("a", maxPreviewBytes-2)), []byte("日b")...)
	got := makePreviewWithEncoding(utf8Body, int64(len(utf8Body)), "", "text/plain; charset=utf-8")
	if strings.ContainsRune(got, '\uFFFD') {
		t.Fatalf("truncated UTF-8 preview contains replacement char: ...%q", got[len(got)-32:])
	}
	if !strings.HasSuffix(got, "\n...[truncated]") {
		t.Fatalf("truncated UTF-8 preview missing marker: ...%q", got[len(got)-32:])
	}
}

func TestPreviewBinaryStillBinary(t *testing.T) {
	body := []byte{0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D}
	got := makePreviewWithEncoding(body, int64(len(body)), "", "image/png")
	if !strings.HasPrefix(got, "[binary 12 bytes] base64:") {
		t.Fatalf("binary preview = %q", got)
	}
}

func TestBuildRespBodyBase64Image(t *testing.T) {
	png := []byte{0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3}
	got, truncated := buildRespBodyBase64(png, int64(len(png)), "", "image/png")
	if truncated {
		t.Fatal("small image should not be truncated")
	}
	decoded, err := base64.StdEncoding.DecodeString(got)
	if err != nil || !bytes.Equal(decoded, png) {
		t.Fatalf("round trip failed: %v", err)
	}
}

func TestBuildRespBodyBase64TextSkipped(t *testing.T) {
	body := []byte(`{"hello":"world"}`)
	if got, _ := buildRespBodyBase64(body, int64(len(body)), "", "application/json; charset=utf-8"); got != "" {
		t.Fatalf("JSON body should not be stored, got %q", got)
	}
	// Mislabeled image (declared text) is still stored via magic bytes.
	png := []byte{0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A}
	if got, _ := buildRespBodyBase64(png, int64(len(png)), "", "text/html"); got == "" {
		t.Fatal("mislabeled PNG should be stored")
	}
	// Undeclared plain text is skipped; undeclared binary is stored.
	if got, _ := buildRespBodyBase64([]byte("plain text"), 10, "", ""); got != "" {
		t.Fatal("undeclared text should not be stored")
	}
	if got, _ := buildRespBodyBase64([]byte{1, 0, 2, 0}, 4, "", ""); got == "" {
		t.Fatal("undeclared binary should be stored")
	}
}

func TestBuildRespBodyBase64Truncated(t *testing.T) {
	buf := make([]byte, maxRespBodyBytes)
	copy(buf, []byte{0xFF, 0xD8, 0xFF})
	got, truncated := buildRespBodyBase64(buf, int64(maxRespBodyBytes)+100, "", "image/jpeg")
	if !truncated {
		t.Fatal("over-cap body should be marked truncated")
	}
	if len(got) == 0 {
		t.Fatal("truncated body should still store the prefix")
	}
}

func TestBuildRespBodyBase64Gzip(t *testing.T) {
	png := []byte{0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 9, 9, 9}
	var compressed bytes.Buffer
	gz := gzip.NewWriter(&compressed)
	if _, err := gz.Write(png); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	got, _ := buildRespBodyBase64(compressed.Bytes(), int64(compressed.Len()), "gzip", "image/png")
	decoded, err := base64.StdEncoding.DecodeString(got)
	if err != nil || !bytes.Equal(decoded, png) {
		t.Fatalf("gzip image should be stored decompressed: %v", err)
	}
}

func TestShouldBufferRespBody(t *testing.T) {
	if !shouldBufferRespBody("video/mp4", 100<<20) {
		t.Fatal("video should buffer even when large")
	}
	if shouldBufferRespBody("text/html", 100<<20) {
		t.Fatal("large declared text should not buffer")
	}
	if !shouldBufferRespBody("text/html", 1024) {
		t.Fatal("small declared text buffers for magic sniffing")
	}
	if !shouldBufferRespBody("", -1) {
		t.Fatal("unknown type should buffer")
	}
}

func TestCaptureStorePause(t *testing.T) {
	store := newCaptureStore(10)
	store.add(Capture{Method: "GET"})
	store.setPaused(true)
	store.add(Capture{Method: "GET"})
	store.add(Capture{Method: "POST"})
	if got := len(store.snapshot()); got != 1 {
		t.Fatalf("paused store should keep 1 capture, got %d", got)
	}
	store.setPaused(false)
	store.add(Capture{Method: "GET"})
	if got := len(store.snapshot()); got != 2 {
		t.Fatalf("resumed store should record again, got %d", got)
	}
}

func TestCaptureStoreRespBodyBudget(t *testing.T) {
	store := newCaptureStore(100)
	big := strings.Repeat("A", (maxStoredRespBodyChars/2)+1024)
	for i := 0; i < 3; i++ {
		store.add(Capture{Method: "GET", RespBodyBase64: big})
	}
	items := store.snapshot() // newest first
	if items[0].RespBodyBase64 == "" {
		t.Fatal("newest body should be kept")
	}
	kept := 0
	for _, item := range items {
		if item.RespBodyBase64 != "" {
			kept++
		} else if !item.RespBodyTruncated {
			t.Fatal("evicted body should be marked truncated")
		}
	}
	if kept >= 3 {
		t.Fatalf("budget should evict oldest bodies, kept %d", kept)
	}
}
