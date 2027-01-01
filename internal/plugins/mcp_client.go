package plugins

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"time"
)

// MCPRequestTimeout bounds one request to an MCP server.
const MCPRequestTimeout = 30 * time.Second

// MCPTool is one tool an MCP server advertises (tools/list).
type MCPTool struct {
	Name        string
	Description string
	InputSchema map[string]any
}

// MCPToolAnswer is what one tools/call answered.
type MCPToolAnswer struct {
	Text    string
	IsError bool
}

// MCPGateway is what the app needs from one MCP server.
type MCPGateway interface {
	ListTools(ctx context.Context) ([]MCPTool, error)
	CallTool(ctx context.Context, name string, arguments map[string]any) (MCPToolAnswer, error)
	Close()
}

// HTTPMCPGateway speaks the MCP Streamable HTTP transport.
type HTTPMCPGateway struct {
	Endpoint string
	Token    string
	HTTP     *http.Client

	mu          sync.Mutex
	sessionID   string
	protocolVer string
	nextID      int64
	initialized bool
}

// NewHTTPMCPGateway builds a gateway for one server.
func NewHTTPMCPGateway(endpoint, token string) *HTTPMCPGateway {
	return &HTTPMCPGateway{Endpoint: endpoint, Token: token, HTTP: &http.Client{}}
}

func (g *HTTPMCPGateway) client() *http.Client {
	if g.HTTP == nil {
		g.HTTP = &http.Client{}
	}
	return g.HTTP
}

// Close drops the session so the next call reconnects.
func (g *HTTPMCPGateway) Close() {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.sessionID = ""
	g.initialized = false
}

func (g *HTTPMCPGateway) ensureInit(ctx context.Context) error {
	g.mu.Lock()
	if g.initialized {
		g.mu.Unlock()
		return nil
	}
	g.mu.Unlock()

	res, err := g.request(ctx, "initialize", map[string]any{
		"protocolVersion": "2025-03-26",
		"capabilities":    map[string]any{},
		"clientInfo":      map[string]any{"name": "snya", "version": "1.0.0"},
	}, true)
	if err != nil {
		return err
	}
	proto := "2025-03-26"
	if m, ok := res.(map[string]any); ok {
		if p, ok := m["protocolVersion"].(string); ok && p != "" {
			proto = p
		}
	}
	g.mu.Lock()
	g.protocolVer = proto
	g.initialized = true
	g.mu.Unlock()
	// notifications/initialized has no response; a server that refuses it will
	// say so on the next call.
	_, _ = g.notify(ctx, "notifications/initialized", map[string]any{})
	return nil
}

func (g *HTTPMCPGateway) ListTools(ctx context.Context) ([]MCPTool, error) {
	if err := g.ensureInit(ctx); err != nil {
		return nil, err
	}
	var out []MCPTool
	cursor := ""
	for page := 0; page < 20; page++ {
		params := map[string]any{}
		if cursor != "" {
			params["cursor"] = cursor
		}
		res, err := g.request(ctx, "tools/list", params, true)
		if err != nil {
			g.Close()
			return nil, err
		}
		m, _ := res.(map[string]any)
		if m == nil {
			return nil, errors.New("invalid tools/list response")
		}
		rawTools, _ := m["tools"].([]any)
		for _, item := range rawTools {
			tm, ok := item.(map[string]any)
			if !ok {
				continue
			}
			name, _ := tm["name"].(string)
			if strings.TrimSpace(name) == "" {
				continue
			}
			desc, _ := tm["description"].(string)
			if desc == "" {
				desc = "No description"
			}
			var schema map[string]any
			if s, ok := tm["inputSchema"].(map[string]any); ok {
				schema = s
			} else if s, ok := tm["input_schema"].(map[string]any); ok {
				schema = s
			}
			out = append(out, MCPTool{Name: name, Description: desc, InputSchema: schema})
		}
		next, _ := m["nextCursor"].(string)
		if next == "" {
			break
		}
		cursor = next
	}
	return out, nil
}

func (g *HTTPMCPGateway) CallTool(ctx context.Context, name string, arguments map[string]any) (MCPToolAnswer, error) {
	if err := g.ensureInit(ctx); err != nil {
		return MCPToolAnswer{}, err
	}
	if arguments == nil {
		arguments = map[string]any{}
	}
	res, err := g.request(ctx, "tools/call", map[string]any{"name": name, "arguments": arguments}, true)
	if err != nil {
		g.Close()
		return MCPToolAnswer{}, err
	}
	m, _ := res.(map[string]any)
	if m == nil {
		return MCPToolAnswer{}, errors.New("invalid tools/call response")
	}
	var parts []string
	if content, ok := m["content"].([]any); ok {
		for _, item := range content {
			cm, ok := item.(map[string]any)
			if !ok {
				continue
			}
			typ, _ := cm["type"].(string)
			if typ == "text" {
				if text, ok := cm["text"].(string); ok {
					parts = append(parts, text)
				}
			} else {
				if typ == "" {
					typ = "content"
				}
				parts = append(parts, "["+typ+"]")
			}
		}
	}
	text := strings.Join(parts, "\n")
	if len(parts) == 0 {
		if structured, ok := m["structuredContent"]; ok && structured != nil {
			if b, err := json.Marshal(structured); err == nil {
				text = string(b)
			}
		}
	}
	isErr, _ := m["isError"].(bool)
	return MCPToolAnswer{Text: text, IsError: isErr}, nil
}

func (g *HTTPMCPGateway) nextRequestID() int64 {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.nextID++
	return g.nextID
}

func (g *HTTPMCPGateway) headers(hasBody bool) map[string]string {
	g.mu.Lock()
	defer g.mu.Unlock()
	h := map[string]string{"Accept": "application/json, text/event-stream"}
	if hasBody {
		h["Content-Type"] = "application/json"
	}
	if g.Token != "" {
		h["Authorization"] = "Bearer " + g.Token
	}
	if g.sessionID != "" {
		h["Mcp-Session-Id"] = g.sessionID
	}
	if g.protocolVer != "" {
		h["MCP-Protocol-Version"] = g.protocolVer
	}
	return h
}

func (g *HTTPMCPGateway) notify(ctx context.Context, method string, params map[string]any) (bool, error) {
	body, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "method": method, "params": params})
	rctx, cancel := context.WithTimeout(ctx, MCPRequestTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(rctx, http.MethodPost, g.Endpoint, bytes.NewReader(body))
	if err != nil {
		return false, err
	}
	for k, v := range g.headers(true) {
		req.Header.Set(k, v)
	}
	resp, err := g.client().Do(req)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()
	if sid := resp.Header.Get("Mcp-Session-Id"); sid != "" {
		g.mu.Lock()
		g.sessionID = sid
		g.mu.Unlock()
	}
	_, _ = io.Copy(io.Discard, resp.Body)
	if resp.StatusCode >= 200 && resp.StatusCode < 300 {
		return true, nil
	}
	return false, fmt.Errorf("MCP server answered HTTP %d", resp.StatusCode)
}

func (g *HTTPMCPGateway) request(ctx context.Context, method string, params map[string]any, wantResult bool) (any, error) {
	id := g.nextRequestID()
	body, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": params})
	rctx, cancel := context.WithTimeout(ctx, MCPRequestTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(rctx, http.MethodPost, g.Endpoint, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	for k, v := range g.headers(true) {
		req.Header.Set(k, v)
	}
	resp, err := g.client().Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if sid := resp.Header.Get("Mcp-Session-Id"); sid != "" {
		g.mu.Lock()
		g.sessionID = sid
		g.mu.Unlock()
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		data, _ := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
		msg := strings.TrimSpace(string(data))
		if len(msg) > 200 {
			msg = msg[:200]
		}
		if msg != "" {
			return nil, fmt.Errorf("MCP server answered HTTP %d: %s", resp.StatusCode, msg)
		}
		return nil, fmt.Errorf("MCP server answered HTTP %d", resp.StatusCode)
	}
	if !wantResult || resp.StatusCode == http.StatusAccepted {
		_, _ = io.Copy(io.Discard, resp.Body)
		return nil, nil
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	var payload map[string]any
	if strings.Contains(ct, "text/event-stream") {
		payload, err = readMCPEventResponse(resp.Body, id)
	} else {
		data, rerr := io.ReadAll(io.LimitReader(resp.Body, 16*1024*1024))
		if rerr != nil {
			return nil, rerr
		}
		err = json.Unmarshal(data, &payload)
	}
	if err != nil {
		return nil, err
	}
	if payload == nil {
		return nil, errors.New("MCP server returned no response")
	}
	if errObj, ok := payload["error"].(map[string]any); ok {
		msg, _ := errObj["message"].(string)
		if msg == "" {
			msg = "MCP request failed"
		}
		return nil, errors.New(msg)
	}
	return payload["result"], nil
}

func readMCPEventResponse(r io.Reader, id int64) (map[string]any, error) {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)
	var dataLines []string
	var found map[string]any
	dispatch := func() bool {
		if len(dataLines) == 0 {
			return false
		}
		payload := strings.Join(dataLines, "\n")
		dataLines = dataLines[:0]
		var m map[string]any
		if json.Unmarshal([]byte(payload), &m) != nil || m == nil {
			return false
		}
		// Skip notifications and responses to other requests.
		if rawID, ok := m["id"]; ok {
			if f, ok := rawID.(float64); ok && int64(f) != id {
				return false
			}
			if _, hasResult := m["result"]; hasResult {
				found = m
				return true
			}
			if _, hasError := m["error"]; hasError {
				found = m
				return true
			}
		}
		return false
	}
	for scanner.Scan() {
		line := scanner.Text()
		if line == "" {
			if dispatch() {
				return found, nil
			}
			continue
		}
		if strings.HasPrefix(line, "data:") {
			dataLines = append(dataLines, strings.TrimSpace(strings.TrimPrefix(line, "data:")))
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}
	if dispatch() {
		return found, nil
	}
	if found != nil {
		return found, nil
	}
	return nil, io.EOF
}
