package plugins

import (
	"encoding/json"
	"errors"
	"net/url"
	"strings"
)

// MCPConfigServer is one server read from a pasted configuration file.
type MCPConfigServer struct {
	Name  string
	URL   string
	Token string
	Note  string
}

// MCPConfigImport is what one pasted configuration file adds up to.
type MCPConfigImport struct {
	Servers []MCPConfigServer
	Skipped []string
}

var serverListKeys = []string{"mcpServers", "servers", "context_servers"}

// MCPEndpoint returns the http(s) endpoint url names, or "" when it is not one
// this app can connect to.
func MCPEndpoint(raw string) string {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme == "" || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return ""
	}
	return u.String()
}

// ReadMCPConfig parses another MCP client's configuration JSON into servers
// this app can connect to, reporting what it left out.
func ReadMCPConfig(text string) (MCPConfigImport, error) {
	var decoded any
	if err := json.Unmarshal([]byte(text), &decoded); err != nil {
		return MCPConfigImport{}, errors.New("that is not JSON; paste the configuration file's contents")
	}
	root, ok := decoded.(map[string]any)
	if !ok {
		return MCPConfigImport{}, errors.New("that JSON is not an object of servers; paste the configuration file or its mcpServers object")
	}
	list := root
	for _, key := range serverListKeys {
		v, present := root[key]
		if !present {
			continue
		}
		m, ok := v.(map[string]any)
		if !ok {
			return MCPConfigImport{}, errors.New("the `" + key + "` value is not an object of servers")
		}
		list = m
		break
	}
	if len(list) == 0 {
		return MCPConfigImport{}, errors.New("that JSON names no MCP servers")
	}
	var out MCPConfigImport
	for name, defRaw := range list {
		name = strings.TrimSpace(name)
		label := name
		if label == "" {
			label = "An unnamed entry"
		}
		def, ok := defRaw.(map[string]any)
		if !ok {
			out.Skipped = append(out.Skipped, label+" is not a server definition.")
			continue
		}
		rawURL := strings.TrimSpace(strOf(def["url"]))
		if rawURL == "" {
			command := strings.TrimSpace(strOf(def["command"]))
			if command == "" {
				out.Skipped = append(out.Skipped, label+" names no url.")
			} else {
				out.Skipped = append(out.Skipped, label+" runs the local command `"+command+"`, and this app reaches servers over HTTP only. Start it with an HTTP endpoint and add that.")
			}
			continue
		}
		endpoint := MCPEndpoint(rawURL)
		if endpoint == "" {
			out.Skipped = append(out.Skipped, label+" points at "+rawURL+", which is not an http:// or https:// endpoint.")
			continue
		}
		var token string
		var dropped []string
		if headers, ok := def["headers"].(map[string]any); ok {
			for hk, hv := range headers {
				key := strings.TrimSpace(hk)
				value := strings.TrimSpace(strOf(hv))
				if value == "" {
					continue
				}
				if strings.EqualFold(key, "authorization") {
					if strings.HasPrefix(strings.ToLower(value), "bearer ") {
						token = strings.TrimSpace(value[7:])
					} else {
						token = value
					}
				} else {
					dropped = append(dropped, key)
				}
			}
		}
		var notes []string
		if len(dropped) > 0 {
			notes = append(notes, "Headers "+strings.Join(dropped, ", ")+" are not carried over; only the bearer token is.")
		}
		transport := strings.ToLower(strings.TrimSpace(strOf(def["type"])))
		if transport == "" {
			transport = strings.ToLower(strings.TrimSpace(strOf(def["transport"])))
		}
		if transport == "sse" {
			notes = append(notes, "It is declared as an SSE server, and this app speaks Streamable HTTP.")
		}
		display := name
		if display == "" {
			u, _ := url.Parse(endpoint)
			display = u.Host
		}
		srv := MCPConfigServer{Name: display, URL: endpoint, Token: token}
		if len(notes) > 0 {
			srv.Note = strings.Join(notes, " ")
		}
		out.Servers = append(out.Servers, srv)
	}
	return out, nil
}

func strOf(v any) string {
	if v == nil {
		return ""
	}
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}
