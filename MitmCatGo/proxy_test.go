package main

import (
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestProxyHTTPMethodsAndIncrementalCaptures(t *testing.T) {
	captures.clear()

	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/get":
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"ok":true}`))
		case "/post":
			body, _ := io.ReadAll(r.Body)
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusCreated)
			_, _ = w.Write(body)
		case "/nocontent":
			w.WriteHeader(http.StatusNoContent)
		case "/stream":
			w.Header().Set("Content-Type", "text/event-stream")
			w.WriteHeader(http.StatusOK)
			flusher, _ := w.(http.Flusher)
			for i := 0; i < 3; i++ {
				_, _ = w.Write([]byte("data: chunk\n\n"))
				if flusher != nil {
					flusher.Flush()
				}
			}
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer upstream.Close()

	const testPort = 18453
	if err := startMitm(testPort); err != nil {
		t.Fatalf("startMitm: %v", err)
	}
	defer stopMitm()

	proxyURL, _ := url.Parse("http://127.0.0.1:18453")
	client := &http.Client{
		Timeout: 10 * time.Second,
		Transport: &http.Transport{
			Proxy: http.ProxyURL(proxyURL),
		},
	}

	// 1. GET
	r1, err := client.Get(upstream.URL + "/get")
	if err != nil {
		t.Fatalf("GET: %v", err)
	}
	b1, _ := io.ReadAll(r1.Body)
	r1.Body.Close()
	if r1.StatusCode != 200 || string(b1) != `{"ok":true}` {
		t.Fatalf("unexpected GET response: %d %q", r1.StatusCode, string(b1))
	}

	// 2. POST with Content-Length
	payload := `{"msg":"hello post"}`
	r2, err := client.Post(upstream.URL+"/post", "application/json", strings.NewReader(payload))
	if err != nil {
		t.Fatalf("POST CL: %v", err)
	}
	b2, _ := io.ReadAll(r2.Body)
	r2.Body.Close()
	if r2.StatusCode != 201 || string(b2) != payload {
		t.Fatalf("unexpected POST CL response: %d %q", r2.StatusCode, string(b2))
	}

	// 3. POST with chunked Transfer-Encoding and Expect header
	pr, pw := io.Pipe()
	go func() {
		_, _ = pw.Write([]byte(`{"chunked":123}`))
		_ = pw.Close()
	}()
	req3, _ := http.NewRequest(http.MethodPost, upstream.URL+"/post", pr)
	req3.Header.Set("Content-Type", "application/json")
	req3.Header.Set("Expect", "100-continue")
	r3, err := client.Do(req3)
	if err != nil {
		t.Fatalf("POST chunked: %v", err)
	}
	b3, _ := io.ReadAll(r3.Body)
	r3.Body.Close()
	if r3.StatusCode != 201 || string(b3) != `{"chunked":123}` {
		t.Fatalf("unexpected POST chunked response: %d %q", r3.StatusCode, string(b3))
	}

	// 4. 204 No Content followed by another POST on the same keep-alive connection
	r4, err := client.Get(upstream.URL + "/nocontent")
	if err != nil {
		t.Fatalf("GET 204: %v", err)
	}
	_, _ = io.ReadAll(r4.Body)
	r4.Body.Close()
	if r4.StatusCode != 204 {
		t.Fatalf("expected 204, got %d", r4.StatusCode)
	}

	r5, err := client.Post(upstream.URL+"/stream", "application/json", strings.NewReader(`{"stream":true}`))
	if err != nil {
		t.Fatalf("POST stream: %v", err)
	}
	b5, _ := io.ReadAll(r5.Body)
	r5.Body.Close()
	if r5.StatusCode != 200 || !strings.Contains(string(b5), "data: chunk") {
		t.Fatalf("unexpected stream response: %d %q", r5.StatusCode, string(b5))
	}

	// Verify incremental capture fetching
	all := captures.snapshot()
	if len(all) != 5 {
		t.Fatalf("expected 5 captures, got %d", len(all))
	}
	midID := all[2].ID // 3rd newest -> 2 captures are newer
	rawSince := capturesSinceJSON(midID)
	var since []Capture
	if err := json.Unmarshal([]byte(rawSince), &since); err != nil {
		t.Fatalf("unmarshal since: %v", err)
	}
	if len(since) != 2 {
		t.Fatalf("expected 2 incremental captures after id %d, got %d", midID, len(since))
	}
	if capturesSinceJSON(all[0].ID) != "[]" {
		t.Fatalf("expected empty incremental array, got %s", capturesSinceJSON(all[0].ID))
	}
}

func TestControlEndpointAuthAndMixedTLSBypass(t *testing.T) {
	captures.clear()
	setControlToken("0123456789abcdef0123456789abcdef")
	defer setControlToken("")

	const testPort = 18454
	if err := startMitm(testPort); err != nil {
		t.Fatalf("startMitm: %v", err)
	}
	defer stopMitm()

	directClient := &http.Client{
		Timeout:   5 * time.Second,
		Transport: &http.Transport{Proxy: nil},
	}

	// Missing token must be rejected with 403 and not captured.
	resp, err := directClient.Get("http://127.0.0.1:18454/__mitmcat__/captures?after=0")
	if err != nil {
		t.Fatalf("unauthorized control req: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 without token, got %d", resp.StatusCode)
	}

	// Valid token returns JSON captures and ping ok.
	req, _ := http.NewRequest(http.MethodGet, "http://127.0.0.1:18454/__mitmcat__/ping", nil)
	req.Header.Set("X-MitmCat-Token", "0123456789abcdef0123456789abcdef")
	resp, err = directClient.Do(req)
	if err != nil {
		t.Fatalf("authorized ping: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || string(body) != "ok" {
		t.Fatalf("expected 200 ok, got %d %q", resp.StatusCode, string(body))
	}

	// Verify mixed-TLS host auto-bypasses after 3 hard rejections even if it worked once.
	p, err := newProxy()
	if err != nil {
		t.Fatalf("newProxy: %v", err)
	}
	p.markMITMWorked("edith.xiaohongshu.com", "443")
	if p.recordTLSRejection("edith.xiaohongshu.com", "443", true) {
		t.Fatal("should not bypass on 1st rejection after working")
	}
	if p.recordTLSRejection("edith.xiaohongshu.com", "443", true) {
		t.Fatal("should not bypass on 2nd rejection after working")
	}
	if !p.recordTLSRejection("edith.xiaohongshu.com", "443", true) {
		t.Fatal("should auto-bypass on 3rd hard rejection even after working")
	}
	if !p.shouldBypass("edith.xiaohongshu.com", "443") {
		t.Fatal("expected host to be bypassed")
	}
	// Concurrent in-flight success must not clear an active bypass.
	p.markMITMWorked("edith.xiaohongshu.com", "443")
	if !p.shouldBypass("edith.xiaohongshu.com", "443") {
		t.Fatal("markMITMWorked must not clear active bypass")
	}
}

func TestMakePreviewWithEncodingBrotli(t *testing.T) {
	// Real AdMob pubsetting response captured on iOS 15: JSON, Content-Encoding: br.
	raw, err := base64.StdEncoding.DecodeString("EywCAGRxrpSP7rB4dc+KLWXEzRH0B84J7ItOG86jKeiC93MmyA+lZyyDp98rm8YjV9ju8t1+CzZhkBNhX40/QpkHOVFA+yLQSZponaarWMVGG/FvEq655sqkwKCJgsaqjuOzAhFsy8aEQS2VDdqKwF4B9RawV+8Z1Cf6UweYNSZXe/j2WwitVCLkr2eQV7MrsN4SpmC6DbY3bMG8LGva1RWcuh50UPQQTm4L9vsKEC6ChbvH1/d7YFC7vkLQTGUauAQEgtg31md0tEO330UoCjJK+IKcYZnrf1mwYs5VDuZtrkrbmbAAP0ysSpRKBY+1iFPbu601VVrxuDDNqlC8NtpUxnAODFdd1WxXI19At25Tb3ebvmS25Jl+I3y9e7t7efpaBCAy/K8H")
	if err != nil {
		t.Fatal(err)
	}
	got := makePreviewWithEncoding(raw, int64(len(raw)), "br", "application/json; charset=utf-8")
	if !strings.HasPrefix(got, `{"status":1,"app_id":"ca-app-pub-7121772290608784~8137373682"`) {
		t.Fatalf("unexpected preview: %.120s", got)
	}
}
