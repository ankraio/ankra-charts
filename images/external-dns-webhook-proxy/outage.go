package main

// What the proxy does while the webhook provider does not answer.
//
// external-dns (v0.21.0 through v0.23.0) treats the two ways a provider can
// fail very differently. A 5xx answer to /records or /adjustendpoints is a
// soft error: it is logged and the next pass tries again. A request that gets
// no answer at all, because external-dns's own client timeout ran out, is
// fatal: the process exits. The restarted process then negotiates (GET /)
// before anything else, gives up after five tries, and exits again for as long
// as the provider is away. One slow minute at the provider became a crash loop
// in every cluster that uses it.
//
// So the proxy always answers before external-dns gives up, and once the
// provider has negotiated it repeats that answer to a restarted external-dns
// until the provider is back.

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"mime"
	"net/http"
	"net/url"
	"strconv"
	"sync"
	"time"
)

const (
	// upstreamTimeout bounds one upstream call, reading the answer included.
	// external-dns allows a webhook call 15 seconds (its read and write
	// timeouts, 5s and 10s by default, added together), so it has to be
	// shorter than that with room for the answer to travel back.
	upstreamTimeout = 12 * time.Second
	// maximumBufferedBody is how much of an answer is read before any of it is
	// passed on. An answer cut off after its status line has gone out can no
	// longer become a 5xx, and external-dns exits on the broken JSON. What lies
	// beyond the limit is streamed, so a very large zone still works inside
	// the sidecar's memory limit.
	maximumBufferedBody = 8 << 20
	// webhookMediaType is the media type of a webhook provider's answers,
	// whatever version parameter it carries.
	webhookMediaType = "application/external.dns.webhook+json"
)

// errUpstreamTimeout is the cause of a call cut off by upstreamTimeout, as
// opposed to one external-dns itself gave up on.
var errUpstreamTimeout = errors.New("the webhook provider did not answer in time")

// outageTransport forwards a call upstream within a time limit and answers a
// negotiation the provider fails from the last one that succeeded.
type outageTransport struct {
	next     http.RoundTripper
	upstream *url.URL
	timeout  time.Duration
	logger   *slog.Logger
	redactor redactor

	negotiationLock sync.Mutex
	negotiation     *negotiationAnswer
}

// negotiationAnswer is a successful answer to GET /: the provider's domain
// filter. It carries no credential.
type negotiationAnswer struct {
	contentType string
	body        []byte
}

func (transport *outageTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	if request.Method != http.MethodGet || localPath(transport.upstream, request.URL.Path) != "/" {
		return transport.forward(request)
	}

	// Without an Accept-Encoding of its own the request is compressed and
	// decompressed by the transport, so the remembered body is always plain.
	negotiationRequest := request.Clone(request.Context())
	negotiationRequest.Header.Del("Accept-Encoding")
	response, forwardError := transport.forward(negotiationRequest)
	if forwardError == nil && response.StatusCode < http.StatusInternalServerError {
		return transport.remember(response)
	}

	remembered := transport.remembered()
	if remembered == nil {
		return response, forwardError
	}
	var reason string
	if forwardError != nil {
		reason = transport.redactor.redact(describeError(forwardError))
	} else {
		reason = "status " + strconv.Itoa(response.StatusCode)
		_ = response.Body.Close()
	}
	transport.logger.Warn("the webhook provider is not answering; repeating its last negotiation", "reason", reason)
	return remembered.response(request), nil
}

// forward sends one call upstream and holds the answer back until it has
// arrived, so that a provider that stalls at any point ends in an error the
// proxy can still turn into a 5xx.
func (transport *outageTransport) forward(request *http.Request) (*http.Response, error) {
	limited, cancel := context.WithTimeoutCause(request.Context(), transport.timeout, errUpstreamTimeout)
	response, roundTripError := transport.next.RoundTrip(request.WithContext(limited))
	if roundTripError != nil {
		defer cancel()
		return nil, timeoutCause(limited, roundTripError)
	}
	buffered, readError := io.ReadAll(io.LimitReader(response.Body, maximumBufferedBody))
	if readError != nil {
		defer cancel()
		_ = response.Body.Close()
		return nil, fmt.Errorf("reading the answer: %w", timeoutCause(limited, readError))
	}
	response.Body = &bufferedBody{
		Reader: io.MultiReader(bytes.NewReader(buffered), response.Body),
		rest:   response.Body,
		cancel: cancel,
	}
	return response, nil
}

// timeoutCause names the proxy's own time limit when that is what ended the
// call, and returns the error unchanged otherwise.
func timeoutCause(limited context.Context, callError error) error {
	if errors.Is(context.Cause(limited), errUpstreamTimeout) {
		return errUpstreamTimeout
	}
	return callError
}

// remember keeps a negotiation external-dns would accept, and passes every
// other answer through untouched: a 4xx says the credential or the URL is
// wrong, which external-dns has to see.
func (transport *outageTransport) remember(response *http.Response) (*http.Response, error) {
	contentType := response.Header.Get("Content-Type")
	mediaType, _, parseError := mime.ParseMediaType(contentType)
	if response.StatusCode != http.StatusOK || parseError != nil || mediaType != webhookMediaType {
		return response, nil
	}
	body, readError := io.ReadAll(response.Body)
	_ = response.Body.Close()
	if readError != nil {
		return nil, fmt.Errorf("reading the negotiation: %w", readError)
	}
	response.Body = io.NopCloser(bytes.NewReader(body))

	transport.negotiationLock.Lock()
	defer transport.negotiationLock.Unlock()
	transport.negotiation = &negotiationAnswer{contentType: contentType, body: body}
	return response, nil
}

func (transport *outageTransport) remembered() *negotiationAnswer {
	transport.negotiationLock.Lock()
	defer transport.negotiationLock.Unlock()
	return transport.negotiation
}

func (answer *negotiationAnswer) response(request *http.Request) *http.Response {
	return &http.Response{
		StatusCode:    http.StatusOK,
		Status:        "200 OK",
		Proto:         "HTTP/1.1",
		ProtoMajor:    1,
		ProtoMinor:    1,
		Header:        http.Header{"Content-Type": {answer.contentType}},
		Body:          io.NopCloser(bytes.NewReader(answer.body)),
		ContentLength: int64(len(answer.body)),
		Request:       request,
	}
}

// bufferedBody reads the buffered start of an answer and then whatever is
// left of it, and releases the call's time limit when it is closed.
type bufferedBody struct {
	io.Reader
	rest   io.Closer
	cancel context.CancelFunc
}

func (body *bufferedBody) Close() error {
	defer body.cancel()
	return body.rest.Close()
}
