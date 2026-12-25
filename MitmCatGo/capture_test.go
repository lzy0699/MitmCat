package main

import (
	"bytes"
	"compress/gzip"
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
