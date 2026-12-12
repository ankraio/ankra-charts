package main

import (
	"bytes"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

const (
	testTimeout            = 200 * time.Millisecond
	negotiationContentType = "application/external.dns.webhook+json;version=1"
	negotiationBody        = `{"include":["example.com"]}`
)

// switchableProvider is a webhook provider whose behaviour a test changes
// while the proxy in front of it keeps running.
type switchableProvider struct {
	handler atomic.Value
}

func (provider *switchableProvider) become(handler http.HandlerFunc) {
	provider.handler.Store(handler)
}

func answering(status int, contentType string, body string) http.HandlerFunc {
	return func(writer http.ResponseWriter, _ *http.Request) {
		writer.Header().Set("Content-Type", contentType)
		writer.WriteHeader(status)
		_, _ = io.WriteString(writer, body)
	}
}

// stalling never answers; it returns once the proxy gives the call up.
func stalling(_ http.ResponseWriter, request *http.Request) {
	<-request.Context().Done()
}

// stallingMidBody sends a status line and the start of a body, then nothing.
func stallingMidBody(writer http.ResponseWriter, request *http.Request) {
	writer.Header().Set("Content-Type", negotiationContentType)
	_, _ = io.WriteString(writer, `[{"dnsName":`)
	writer.(http.Flusher).Flush()
	<-request.Context().Done()
}

func newOutageProxy(t *testing.T, logOutput io.Writer) (*switchableProvider, string) {
	t.Helper()
	provider := &switchableProvider{}
	upstreamServer := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		provider.handler.Load().(http.HandlerFunc)(writer, request)
	}))
	t.Cleanup(upstreamServer.Close)
	upstream, parseError := parseUpstreamURL(upstreamServer.URL + "/api/external-dns/" + credentialSegment)
	if parseError != nil {
		t.Fatal(parseError)
	}
	proxy := httptest.NewServer(newProxyWithTimeout(
		upstream, slog.New(slog.NewTextHandler(logOutput, nil)), newRedactor(upstream), nil, testTimeout))
	t.Cleanup(proxy.Close)
	return provider, proxy.URL
}

func get(t *testing.T, address string) (int, string, string) {
	t.Helper()
	response, requestError := http.Get(address)
	if requestError != nil {
		t.Fatalf("external-dns would exit on this: %v", requestError)
	}
	defer func() { _ = response.Body.Close() }()
	body, readError := io.ReadAll(response.Body)
	if readError != nil {
		t.Fatalf("external-dns would exit on this: %v", readError)
	}
	return response.StatusCode, response.Header.Get("Content-Type"), string(body)
}

func TestUpstreamTimeoutIsShorterThanTheClientTimeoutOfExternalDNS(t *testing.T) {
	const externalDNSClientTimeout = 15 * time.Second
	if upstreamTimeout > externalDNSClientTimeout-2*time.Second {
		t.Fatalf("upstreamTimeout %s leaves external-dns (%s) no time to read the answer", upstreamTimeout, externalDNSClientTimeout)
	}
}

func TestAStalledProviderIsAnsweredWithARetryableStatus(t *testing.T) {
	for name, stall := range map[string]http.HandlerFunc{
		"before the status line":    stalling,
		"in the middle of the body": stallingMidBody,
	} {
		t.Run(name, func(t *testing.T) {
			var logOutput bytes.Buffer
			provider, proxyURL := newOutageProxy(t, &logOutput)
			provider.become(stall)
			if status, _, _ := get(t, proxyURL+"/records"); status != http.StatusGatewayTimeout {
				t.Fatalf("got %d, want 504", status)
			}
			if !strings.Contains(logOutput.String(), errUpstreamTimeout.Error()) {
				t.Fatalf("the log does not name the timeout: %q", logOutput.String())
			}
		})
	}
}

func TestNegotiationIsRepeatedWhileTheProviderIsAway(t *testing.T) {
	for name, outage := range map[string]http.HandlerFunc{
		"no answer":    stalling,
		"broken body":  stallingMidBody,
		"server error": answering(http.StatusServiceUnavailable, "text/plain", "down"),
	} {
		t.Run(name, func(t *testing.T) {
			var logOutput bytes.Buffer
			provider, proxyURL := newOutageProxy(t, &logOutput)
			provider.become(answering(http.StatusOK, negotiationContentType, negotiationBody))
			get(t, proxyURL+"/")

			provider.become(outage)
			status, contentType, body := get(t, proxyURL+"/")
			if status != http.StatusOK || contentType != negotiationContentType || body != negotiationBody {
				t.Fatalf("got %d %q %q", status, contentType, body)
			}
			if status, _, _ := get(t, proxyURL+"/records"); status < http.StatusInternalServerError {
				t.Fatalf("records answered %d during the outage: only the negotiation may be repeated", status)
			}
			logged := logOutput.String()
			if !strings.Contains(logged, "repeating its last negotiation") {
				t.Fatalf("the repeat was not logged: %q", logged)
			}
			if strings.Contains(logged, credentialSegment) {
				t.Fatalf("the credential reached the log: %q", logged)
			}

			provider.become(answering(http.StatusOK, negotiationContentType, `{"include":["example.org"]}`))
			if _, _, body := get(t, proxyURL+"/"); body != `{"include":["example.org"]}` {
				t.Fatalf("got %q after the provider came back, want its new answer", body)
			}
		})
	}
}

func TestOnlyASuccessfulNegotiationIsRemembered(t *testing.T) {
	for name, first := range map[string]http.HandlerFunc{
		"a provider that never answered": stalling,
		"a wrong content type":           answering(http.StatusOK, "text/html", "<html>"),
		"a rejected credential":          answering(http.StatusUnauthorized, negotiationContentType, negotiationBody),
	} {
		t.Run(name, func(t *testing.T) {
			provider, proxyURL := newOutageProxy(t, io.Discard)
			provider.become(first)
			get(t, proxyURL+"/")
			provider.become(stalling)
			if status, _, _ := get(t, proxyURL+"/"); status != http.StatusGatewayTimeout {
				t.Fatalf("got %d, want 504", status)
			}
		})
	}
}

func TestARejectedCredentialIsNeverHiddenByTheRememberedNegotiation(t *testing.T) {
	provider, proxyURL := newOutageProxy(t, io.Discard)
	provider.become(answering(http.StatusOK, negotiationContentType, negotiationBody))
	get(t, proxyURL+"/")
	provider.become(answering(http.StatusUnauthorized, "text/plain", "revoked"))
	if status, _, _ := get(t, proxyURL+"/"); status != http.StatusUnauthorized {
		t.Fatalf("got %d, want 401", status)
	}
}

func TestAnAnswerBeyondTheBufferArrivesWhole(t *testing.T) {
	provider, proxyURL := newOutageProxy(t, io.Discard)
	large := strings.Repeat("a", maximumBufferedBody+4096)
	provider.become(answering(http.StatusOK, negotiationContentType, large))
	if status, _, body := get(t, proxyURL+"/records"); status != http.StatusOK || body != large {
		t.Fatalf("got %d and %d bytes, want 200 and %d", status, len(body), len(large))
	}
}
