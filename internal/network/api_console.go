package network

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"strings"
)

// --- Models, billing and credentials ---

func (c *Client) ListModelsPage(ctx context.Context, query, provider, typ string, take, offset int) (ModelCatalogPage, error) {
	if take <= 0 {
		take = 50
	}
	params := q(
		"take", fmt.Sprint(take),
		"offset", fmt.Sprint(offset),
		"q", strings.TrimSpace(query),
		"provider", strings.TrimSpace(provider),
		"type", strings.TrimSpace(typ),
	)
	v, headers, err := c.get(ctx, "/persona/models", params)
	if err != nil {
		return ModelCatalogPage{}, err
	}
	page := ModelCatalogPage{}
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			page.Items = append(page.Items, ParseModelInfo(m))
		}
	}
	if total, ok := intHeader(headers, "X-Total"); ok {
		page.Total = total
	} else {
		page.Total = offset + len(page.Items)
	}
	return page, nil
}

func (c *Client) ListAllModels(ctx context.Context) ([]ModelInfo, error) {
	const pageSize, maxPages = 200, 10
	var all []ModelInfo
	for p := 0; p < maxPages; p++ {
		page, err := c.ListModelsPage(ctx, "", "", "", pageSize, p*pageSize)
		if err != nil {
			return nil, err
		}
		all = append(all, page.Items...)
		if len(page.Items) < pageSize || len(all) >= page.Total {
			break
		}
	}
	return all, nil
}

func (c *Client) GetBilling(ctx context.Context) (Billing, error) {
	v, _, err := c.get(ctx, "/persona/billing/me", nil)
	if err != nil {
		return Billing{}, err
	}
	return ParseBilling(asMap(v)), nil
}

func (c *Client) SaveSpendingQuota(ctx context.Context, quota string) error {
	_, err := c.put(ctx, "/persona/billing/me/spending-quota", map[string]any{"spending_quota": quota})
	return err
}

func (c *Client) SettleBilling(ctx context.Context) error {
	_, err := c.post(ctx, "/persona/billing/me/settle", nil)
	return err
}

func (c *Client) ListCredentials(ctx context.Context) ([]Credential, error) {
	v, _, err := c.get(ctx, "/persona/openai/credentials", nil)
	if err != nil {
		return nil, err
	}
	raw := asList(v)
	if m := asMap(v); m != nil {
		raw = asList(m["data"])
	}
	var out []Credential
	for _, item := range raw {
		if m := asMap(item); m != nil {
			out = append(out, ParseCredential(m))
		}
	}
	return out, nil
}

func (c *Client) CreateCredential(ctx context.Context, name, usageLimit, currency string) (CredentialCreated, error) {
	v, err := c.post(ctx, "/persona/openai/credentials", map[string]any{
		"name": strings.TrimSpace(name), "usage_limit": strings.TrimSpace(usageLimit), "usage_currency": strings.ToUpper(strings.TrimSpace(currency)),
	})
	if err != nil {
		return CredentialCreated{}, err
	}
	m := asMap(v)
	if m == nil {
		return CredentialCreated{}, errors.New("credential creation returned no credential")
	}
	return ParseCredentialCreated(m), nil
}

func (c *Client) RevokeCredential(ctx context.Context, id string) error {
	_, err := c.del(ctx, "/persona/openai/credentials/"+pathEsc(id), nil)
	return err
}

func (c *Client) ListLedger(ctx context.Context, query LedgerQuery) ([]LedgerEntry, error) {
	values := url.Values{}
	for k, v := range query.Params() {
		values.Set(k, v)
	}
	v, _, err := c.get(ctx, "/persona/billing/me/ledger", values)
	if err != nil {
		return nil, err
	}
	var out []LedgerEntry
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseLedgerEntry(m))
		}
	}
	return out, nil
}

func (c *Client) LedgerSummary(ctx context.Context, query LedgerQuery) (LedgerSummary, error) {
	values := url.Values{}
	for k, v := range query.Params() {
		values.Set(k, v)
	}
	v, _, err := c.get(ctx, "/persona/billing/me/ledger/summary", values)
	if err != nil {
		return LedgerSummary{}, err
	}
	return ParseLedgerSummary(asMap(v)), nil
}

func (c *Client) WebSearchChoice(ctx context.Context) (WebSearchChoice, error) {
	ev, _, err := c.get(ctx, "/persona/web/search/engines", nil)
	if err != nil {
		return WebSearchChoice{}, err
	}
	pv, _, err := c.get(ctx, "/persona/web/search/preference", nil)
	if err != nil {
		return WebSearchChoice{}, err
	}
	return WebSearchChoice{Catalog: ParseWebSearchCatalog(asMap(ev)), Preference: ParseWebSearchPreference(asMap(pv))}, nil
}

func (c *Client) SetWebSearchPreference(ctx context.Context, engine string) error {
	_, err := c.put(ctx, "/persona/web/search/preference", map[string]any{"engine": engine})
	return err
}

func (c *Client) BillingTimeseries(ctx context.Context, query BillingTimeseriesQuery) (BillingTimeseries, error) {
	values := url.Values{}
	for k, v := range query.Params() {
		values.Set(k, v)
	}
	v, _, err := c.get(ctx, "/persona/billing/me/ledger/timeseries", values)
	if err != nil {
		return BillingTimeseries{}, err
	}
	m := asMap(v)
	if m == nil {
		return BillingTimeseries{}, errors.New("invalid ledger timeseries response")
	}
	return ParseBillingTimeseries(m), nil
}

// --- Providers and BYOK ---

func (c *Client) ListProviders(ctx context.Context) ([]AIProvider, error) {
	v, _, err := c.get(ctx, "/persona/providers", nil)
	if err != nil {
		return nil, err
	}
	var out []AIProvider
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseAIProvider(m))
		}
	}
	return out, nil
}

func (c *Client) CreateProvider(ctx context.Context, input map[string]any) (AIProvider, error) {
	v, err := c.post(ctx, "/persona/providers", input)
	if err != nil {
		return AIProvider{}, err
	}
	m := asMap(v)
	if m == nil {
		return AIProvider{}, errors.New("provider creation returned no provider")
	}
	return ParseAIProvider(m), nil
}

func (c *Client) UpdateProvider(ctx context.Context, id string, patch map[string]any) (AIProvider, error) {
	v, err := c.patch(ctx, "/persona/providers/"+pathEsc(id), patch)
	if err != nil {
		return AIProvider{}, err
	}
	m := asMap(v)
	if m == nil {
		return AIProvider{}, errors.New("provider update returned no provider")
	}
	return ParseAIProvider(m), nil
}

func (c *Client) DeleteProvider(ctx context.Context, id string) error {
	_, err := c.del(ctx, "/persona/providers/"+pathEsc(id), nil)
	return err
}

func (c *Client) DiscoverProviderModels(ctx context.Context, id string, refreshPricing bool) (AIProvider, error) {
	params := url.Values{}
	if refreshPricing {
		params.Set("refresh_pricing", "true")
	}
	resp, err := c.rawRequest(ctx, "POST", "/persona/providers/"+pathEsc(id)+"/discover", params, nil, requestOptions{})
	if err != nil {
		return AIProvider{}, err
	}
	defer resp.Body.Close()
	data, err := readAll(resp.Body)
	if err != nil {
		return AIProvider{}, err
	}
	m, err := parseJSONMap(data)
	if err != nil || m == nil {
		return AIProvider{}, errors.New("provider model discovery returned no provider")
	}
	return ParseAIProvider(m), nil
}

func (c *Client) ByokPresets(ctx context.Context) ([]ByokPreset, error) {
	v, _, err := c.get(ctx, "/persona/byok/presets", nil)
	if err != nil {
		return nil, err
	}
	var out []ByokPreset
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseByokPreset(m))
		}
	}
	return out, nil
}

func (c *Client) ByokCredentials(ctx context.Context) ([]ByokCredential, error) {
	v, _, err := c.get(ctx, "/persona/byok", nil)
	if err != nil {
		return nil, err
	}
	var out []ByokCredential
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseByokCredential(m))
		}
	}
	return out, nil
}

func (c *Client) SetByokCredential(ctx context.Context, provider, name, apiKey string) (ByokCredential, error) {
	v, err := c.put(ctx, "/persona/byok/"+pathEsc(provider), map[string]any{"name": strings.TrimSpace(name), "api_key": strings.TrimSpace(apiKey)})
	if err != nil {
		return ByokCredential{}, err
	}
	m := asMap(v)
	if m == nil {
		return ByokCredential{}, errors.New("BYOK key save returned no credential")
	}
	return ParseByokCredential(m), nil
}

func (c *Client) DeleteByokCredential(ctx context.Context, provider string) error {
	_, err := c.del(ctx, "/persona/byok/"+pathEsc(provider), nil)
	return err
}

// --- Local agent setup ---

func (c *Client) LocalAgentSetupGuide(ctx context.Context, baseURL string) (LocalAgentSetupGuide, error) {
	v, _, err := c.get(ctx, "/persona/local-agents/setup", q("base_url", strings.TrimSpace(baseURL)))
	if err != nil {
		return LocalAgentSetupGuide{}, err
	}
	m := asMap(v)
	if m == nil {
		return LocalAgentSetupGuide{}, errors.New("invalid local agent setup guide")
	}
	return ParseLocalAgentSetupGuide(m), nil
}

type LocalAgentSetupInput struct {
	Target        string
	Mode          string
	Name          string
	AgentIDs      []string
	Providers     []string
	Models        []string
	UsageLimit    string
	UsageCurrency string
	BaseURL       string
}

func (c *Client) SetupLocalAgent(ctx context.Context, in LocalAgentSetupInput) (LocalAgentSetupResult, error) {
	body := map[string]any{"target": strings.TrimSpace(in.Target)}
	if s := strings.TrimSpace(in.Mode); s != "" {
		body["mode"] = s
	}
	if s := strings.TrimSpace(in.Name); s != "" {
		body["name"] = s
	}
	if len(in.AgentIDs) > 0 {
		body["agent_ids"] = in.AgentIDs
	}
	if len(in.Providers) > 0 {
		body["providers"] = in.Providers
	}
	if len(in.Models) > 0 {
		body["models"] = in.Models
	}
	if s := strings.TrimSpace(in.UsageLimit); s != "" {
		body["usage_limit"] = s
	}
	if s := strings.TrimSpace(in.UsageCurrency); s != "" {
		body["usage_currency"] = strings.ToUpper(s)
	}
	if s := strings.TrimSpace(in.BaseURL); s != "" {
		body["base_url"] = s
	}
	v, err := c.post(ctx, "/persona/local-agents/setup", body)
	if err != nil {
		return LocalAgentSetupResult{}, err
	}
	m := asMap(v)
	if m == nil {
		return LocalAgentSetupResult{}, errors.New("invalid local agent setup response")
	}
	return ParseLocalAgentSetupResult(m), nil
}

// --- Memories ---

func (c *Client) ListAgentMemories(ctx context.Context, agentID, query string, limit int) ([]AgentMemory, error) {
	if limit <= 0 {
		limit = 50
	}
	v, _, err := c.get(ctx, "/persona/memories", q("agent_id", agentID, "limit", fmt.Sprint(limit), "q", strings.TrimSpace(query)))
	if err != nil {
		return nil, err
	}
	var out []AgentMemory
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseAgentMemory(m))
		}
	}
	return out, nil
}

func (c *Client) SaveAgentMemory(ctx context.Context, agentID, category, key, content string) (AgentMemory, error) {
	v, err := c.post(ctx, "/persona/memories", map[string]any{
		"agent_id": agentID, "scope": "user", "category": category, "key": key, "content": content, "confidence": 1, "confirmed": true,
	})
	if err != nil {
		return AgentMemory{}, err
	}
	m := asMap(v)
	if m == nil {
		return AgentMemory{}, errors.New("memory save returned no memory")
	}
	return ParseAgentMemory(m), nil
}

func (c *Client) DeleteAgentMemory(ctx context.Context, agentID, memoryID string) error {
	_, err := c.del(ctx, "/persona/memories/"+pathEsc(memoryID), q("agent_id", agentID))
	return err
}

func (c *Client) ResetAgentMemories(ctx context.Context, agentID string) error {
	_, err := c.del(ctx, "/persona/agents/"+pathEsc(agentID)+"/memories", nil)
	return err
}

// --- Inbox, notifications and preferences ---

func (c *Client) ListAgentInbox(ctx context.Context, agentID string) (AgentInbox, error) {
	path := "/persona/agents/inbox"
	if strings.TrimSpace(agentID) != "" {
		path = "/persona/agents/" + pathEsc(strings.TrimSpace(agentID)) + "/inbox"
	}
	v, _, err := c.get(ctx, path, nil)
	if err != nil {
		return AgentInbox{}, err
	}
	m := asMap(v)
	if m == nil {
		return AgentInbox{}, errors.New("invalid inbox response")
	}
	return ParseAgentInbox(m), nil
}

func (c *Client) ListNotifications(ctx context.Context, unreadOnly bool, take, offset int) ([]Notification, error) {
	if take <= 0 {
		take = 50
	}
	params := q("take", fmt.Sprint(take), "offset", fmt.Sprint(offset))
	if unreadOnly {
		params.Set("unread", "true")
	}
	v, _, err := c.get(ctx, "/persona/notifications", params)
	if err != nil {
		return nil, err
	}
	var out []Notification
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseNotification(m))
		}
	}
	return out, nil
}

func (c *Client) MarkNotificationRead(ctx context.Context, id string) (Notification, error) {
	v, err := c.post(ctx, "/persona/notifications/"+pathEsc(id)+"/read", nil)
	if err != nil {
		return Notification{}, err
	}
	m := asMap(v)
	if m == nil {
		return Notification{}, errors.New("invalid notification response")
	}
	return ParseNotification(m), nil
}

func (c *Client) NotificationPreference(ctx context.Context) (NotificationPreference, error) {
	v, _, err := c.get(ctx, "/persona/notifications/preference", nil)
	if err != nil {
		return NotificationPreference{}, err
	}
	return ParseNotificationPreference(asMap(v)), nil
}

func (c *Client) SetNotificationPreference(ctx context.Context, enabled *bool, minPriority *string) (NotificationPreference, error) {
	body := map[string]any{}
	if enabled != nil {
		body["enabled"] = *enabled
	}
	if minPriority != nil {
		body["min_priority"] = *minPriority
	}
	v, err := c.put(ctx, "/persona/notifications/preference", body)
	if err != nil {
		return NotificationPreference{}, err
	}
	return ParseNotificationPreference(asMap(v)), nil
}

// --- Server OAuth, connectors, tool approval and personalization ---

func (c *Client) SolarOAuthStatus(ctx context.Context) (SolarOAuthStatus, error) {
	v, _, err := c.get(ctx, "/persona/auth/oauth/status", nil)
	if err != nil {
		return SolarOAuthStatus{}, err
	}
	return ParseSolarOAuthStatus(asMap(v)), nil
}

func (c *Client) AcceptSolarOAuthTerms(ctx context.Context) (SolarOAuthStatus, error) {
	v, err := c.post(ctx, "/persona/auth/oauth/terms", nil)
	if err != nil {
		return SolarOAuthStatus{}, err
	}
	return ParseSolarOAuthStatus(asMap(v)), nil
}

func (c *Client) StartSolarOAuth(ctx context.Context, redirectURI string, scopes []string) (SolarOAuthStart, error) {
	body := map[string]any{}
	if strings.TrimSpace(redirectURI) != "" {
		body["redirect_uri"] = strings.TrimSpace(redirectURI)
	}
	if len(scopes) > 0 {
		body["scopes"] = scopes
	}
	v, err := c.post(ctx, "/persona/auth/oauth/start", body)
	if err != nil {
		return SolarOAuthStart{}, err
	}
	m := asMap(v)
	if m == nil {
		return SolarOAuthStart{}, errors.New("invalid OAuth start response")
	}
	return ParseSolarOAuthStart(m), nil
}

func (c *Client) ExchangeSolarOAuthCode(ctx context.Context, code, codeVerifier, redirectURI string) (SolarOAuthStatus, error) {
	body := map[string]any{"code": strings.TrimSpace(code)}
	if strings.TrimSpace(codeVerifier) != "" {
		body["code_verifier"] = strings.TrimSpace(codeVerifier)
	}
	if strings.TrimSpace(redirectURI) != "" {
		body["redirect_uri"] = strings.TrimSpace(redirectURI)
	}
	v, err := c.post(ctx, "/persona/auth/oauth/exchange", body)
	if err != nil {
		return SolarOAuthStatus{}, err
	}
	return ParseSolarOAuthStatus(asMap(v)), nil
}

func (c *Client) DisconnectSolarOAuth(ctx context.Context) error {
	_, err := c.del(ctx, "/persona/auth/oauth", nil)
	return err
}

func (c *Client) ListConnectorStatuses(ctx context.Context) ([]ConnectorStatus, error) {
	v, _, err := c.get(ctx, "/persona/connectors", nil)
	if err != nil {
		return nil, err
	}
	raw := asList(v)
	if m := asMap(v); m != nil {
		raw = asList(m["connectors"])
	}
	var out []ConnectorStatus
	for _, item := range raw {
		if m := asMap(item); m != nil {
			out = append(out, ParseConnectorStatus(m))
		}
	}
	return out, nil
}

func (c *Client) ConnectorStatus(ctx context.Context, provider string) (ConnectorStatus, error) {
	v, _, err := c.get(ctx, "/persona/connectors/"+pathEsc(strings.TrimSpace(provider))+"/status", nil)
	if err != nil {
		return ConnectorStatus{}, err
	}
	if m := asMap(v); m != nil {
		return ParseConnectorStatus(m), nil
	}
	return ConnectorStatus{Provider: strings.TrimSpace(provider)}, nil
}

func (c *Client) StartConnectorOAuth(ctx context.Context, provider, redirectURI string, scopes []string) (ConnectorOAuthStart, error) {
	body := map[string]any{}
	if strings.TrimSpace(redirectURI) != "" {
		body["redirect_uri"] = strings.TrimSpace(redirectURI)
	}
	if len(scopes) > 0 {
		body["scopes"] = scopes
	}
	v, err := c.post(ctx, "/persona/connectors/"+pathEsc(strings.TrimSpace(provider))+"/start", body)
	if err != nil {
		return ConnectorOAuthStart{}, err
	}
	m := asMap(v)
	if m == nil {
		return ConnectorOAuthStart{}, errors.New("invalid connector OAuth start response")
	}
	return ConnectorOAuthStart{
		Provider: str(m["provider"]), Broker: str(m["broker"]), AuthorizationURL: str(m["authorization_url"]),
		State: str(m["state"]), Scopes: stringList(m["scopes"]), ExpiresAt: timePtr(m["expires_at"]),
	}, nil
}

func (c *Client) ConnectConnectorWithToken(ctx context.Context, provider, token string) (ConnectorStatus, error) {
	v, err := c.post(ctx, "/persona/connectors/"+pathEsc(strings.TrimSpace(provider))+"/token", map[string]any{"token": strings.TrimSpace(token)})
	if err != nil {
		return ConnectorStatus{}, err
	}
	if m := asMap(v); m != nil {
		return ParseConnectorStatus(m), nil
	}
	return ConnectorStatus{Provider: strings.TrimSpace(provider), Connected: true}, nil
}

func (c *Client) DisconnectConnector(ctx context.Context, provider string) (ConnectorStatus, error) {
	v, err := c.del(ctx, "/persona/connectors/"+pathEsc(strings.TrimSpace(provider)), nil)
	if err != nil {
		return ConnectorStatus{}, err
	}
	if m := asMap(v); m != nil {
		return ParseConnectorStatus(m), nil
	}
	return ConnectorStatus{Provider: strings.TrimSpace(provider)}, nil
}

func (c *Client) ToolApprovalPreference(ctx context.Context) (ToolApprovalPreference, error) {
	v, _, err := c.get(ctx, "/persona/tools/approval-preference", nil)
	if err != nil {
		return ToolApprovalPreference{}, err
	}
	return ParseToolApprovalPreference(asMap(v)), nil
}

func (c *Client) SetToolApprovalPreference(ctx context.Context, mode string, skillModes map[string]string) (ToolApprovalPreference, error) {
	body := map[string]any{"mode": mode}
	if skillModes != nil {
		body["skill_modes"] = skillModes
	}
	v, err := c.put(ctx, "/persona/tools/approval-preference", body)
	if err != nil {
		return ToolApprovalPreference{}, err
	}
	if m := asMap(v); m != nil {
		return ParseToolApprovalPreference(m), nil
	}
	return ToolApprovalPreference{Mode: mode, SkillModes: skillModes}, nil
}

func (c *Client) PersonalizationPreference(ctx context.Context) (PersonalizationPreference, error) {
	v, _, err := c.get(ctx, "/persona/profiles/personalization", nil)
	if err != nil {
		return PersonalizationPreference{}, err
	}
	m := asMap(v)
	if m == nil {
		return PersonalizationPreference{}, errors.New("invalid personalization response")
	}
	return ParsePersonalizationPreference(m), nil
}

func (c *Client) SetPersonalizationPreference(ctx context.Context, enabled, posts, chats, email *bool) (PersonalizationPreference, error) {
	body := map[string]any{}
	if enabled != nil {
		body["personalization_enabled"] = *enabled
	}
	if posts != nil {
		body["allow_posts"] = *posts
	}
	if chats != nil {
		body["allow_chats"] = *chats
	}
	if email != nil {
		body["allow_email"] = *email
	}
	v, err := c.put(ctx, "/persona/profiles/personalization", body)
	if err != nil {
		return PersonalizationPreference{}, err
	}
	m := asMap(v)
	if m == nil {
		return PersonalizationPreference{}, errors.New("invalid personalization response")
	}
	return ParsePersonalizationPreference(m), nil
}

// ApproveDevicePairing approves a personad daemon's pairing code with the
// signed-in Solar account.
func (c *Client) ApproveDevicePairing(ctx context.Context, code string) error {
	_, err := c.post(ctx, "/persona/devices/pair/approve", map[string]any{"code": strings.TrimSpace(code)})
	return err
}
