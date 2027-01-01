package network

import (
	"context"
	"errors"
	"net/url"
	"strings"
)

func kbPath(suffix string) string {
	if suffix == "" {
		return "/persona/knowledge-bases"
	}
	return "/persona/knowledge-bases/" + suffix
}

func (c *Client) ListKnowledgeBases(ctx context.Context) ([]KnowledgeBase, error) {
	v, _, err := c.get(ctx, kbPath(""), nil)
	if err != nil {
		return nil, err
	}
	var out []KnowledgeBase
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseKnowledgeBase(m))
		}
	}
	return out, nil
}

func (c *Client) CreateKnowledgeBase(ctx context.Context, name, description, embeddingModel string, isPublic *bool) (KnowledgeBase, error) {
	body := map[string]any{
		"name": strings.TrimSpace(name), "description": strings.TrimSpace(description), "embedding_model": strings.TrimSpace(embeddingModel),
	}
	if isPublic != nil {
		body["is_public"] = *isPublic
	}
	v, err := c.post(ctx, kbPath(""), body)
	if err != nil {
		return KnowledgeBase{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeBase{}, errors.New("knowledge base creation returned no knowledge base")
	}
	return ParseKnowledgeBase(m), nil
}

func (c *Client) UpdateKnowledgeBase(ctx context.Context, id, name, description string, isPublic *bool) (KnowledgeBase, error) {
	body := map[string]any{"name": strings.TrimSpace(name), "description": strings.TrimSpace(description)}
	if isPublic != nil {
		body["is_public"] = *isPublic
	}
	v, err := c.patch(ctx, kbPath(pathEsc(id)), body)
	if err != nil {
		return KnowledgeBase{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeBase{}, errors.New("knowledge base update returned no knowledge base")
	}
	return ParseKnowledgeBase(m), nil
}

func (c *Client) DeleteKnowledgeBase(ctx context.Context, id string) error {
	_, err := c.del(ctx, kbPath(pathEsc(id)), nil)
	return err
}

func (c *Client) SaveKnowledgeSyncConfig(ctx context.Context, kbID string, cfg KnowledgeSyncConfig) (KnowledgeBase, error) {
	v, err := c.put(ctx, kbPath(pathEsc(kbID)+"/sync"), cfg.ToMap())
	if err != nil {
		return KnowledgeBase{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeBase{}, errors.New("knowledge sync update returned no knowledge base")
	}
	return ParseKnowledgeBase(m), nil
}

func (c *Client) DeleteKnowledgeSyncConfig(ctx context.Context, kbID string) error {
	_, err := c.del(ctx, kbPath(pathEsc(kbID)+"/sync"), nil)
	return err
}

func (c *Client) ListKnowledgeSources(ctx context.Context, kbID string) ([]KnowledgeSource, error) {
	v, _, err := c.get(ctx, kbPath(pathEsc(kbID)+"/sources"), nil)
	if err != nil {
		return nil, err
	}
	var out []KnowledgeSource
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseKnowledgeSource(m))
		}
	}
	return out, nil
}

func (c *Client) CreateKnowledgeSource(ctx context.Context, kbID, driveFileID, title, sourceType string) (KnowledgeSourceDetail, error) {
	body := map[string]any{"drive_file_id": strings.TrimSpace(driveFileID)}
	if strings.TrimSpace(title) != "" {
		body["title"] = strings.TrimSpace(title)
	}
	if strings.TrimSpace(sourceType) != "" {
		body["source_type"] = strings.TrimSpace(sourceType)
	}
	v, err := c.post(ctx, kbPath(pathEsc(kbID)+"/sources"), body)
	if err != nil {
		return KnowledgeSourceDetail{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeSourceDetail{}, errors.New("knowledge source creation returned no source")
	}
	return ParseKnowledgeSourceDetail(m), nil
}

func (c *Client) GetKnowledgeSource(ctx context.Context, kbID, sourceID string) (KnowledgeSourceDetail, error) {
	v, _, err := c.get(ctx, kbPath(pathEsc(kbID)+"/sources/"+pathEsc(sourceID)), nil)
	if err != nil {
		return KnowledgeSourceDetail{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeSourceDetail{}, errors.New("knowledge source lookup returned no source")
	}
	return ParseKnowledgeSourceDetail(m), nil
}

func (c *Client) CreateKnowledgeSourceVersion(ctx context.Context, kbID, sourceID, driveFileID, title, sourceType string) (KnowledgeSourceVersion, error) {
	body := map[string]any{"drive_file_id": strings.TrimSpace(driveFileID)}
	if strings.TrimSpace(title) != "" {
		body["title"] = strings.TrimSpace(title)
	}
	if strings.TrimSpace(sourceType) != "" {
		body["source_type"] = strings.TrimSpace(sourceType)
	}
	v, err := c.post(ctx, kbPath(pathEsc(kbID)+"/sources/"+pathEsc(sourceID)+"/versions"), body)
	if err != nil {
		return KnowledgeSourceVersion{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeSourceVersion{}, errors.New("knowledge source update returned no version")
	}
	return ParseKnowledgeSourceVersion(m), nil
}

func (c *Client) DeleteKnowledgeSource(ctx context.Context, kbID, sourceID string) error {
	_, err := c.del(ctx, kbPath(pathEsc(kbID)+"/sources/"+pathEsc(sourceID)), nil)
	return err
}

type VitePressSyncInput struct {
	URL        string
	Path       string
	SiteURL    string
	PathPrefix string
	Limit      int
}

func (c *Client) SyncKnowledgeBaseFromVitePress(ctx context.Context, kbID string, in VitePressSyncInput) (VitepressSyncReport, error) {
	body := map[string]any{}
	if s := strings.TrimSpace(in.URL); s != "" {
		body["url"] = s
	}
	if s := strings.TrimSpace(in.Path); s != "" {
		body["path"] = s
	}
	if s := strings.TrimSpace(in.SiteURL); s != "" {
		body["site_url"] = s
	}
	if s := strings.TrimSpace(in.PathPrefix); s != "" {
		body["path_prefix"] = s
	}
	if in.Limit > 0 {
		body["limit"] = in.Limit
	}
	// Syncing fetches and converts pages before queueing ingest; the server
	// may take minutes on a large docs checkout.
	resp, err := c.rawRequest(ctx, "POST", kbPath(pathEsc(kbID)+"/sync/vitepress"), nil, body, requestOptions{headers: map[string]string{"Accept": "application/json"}})
	if err != nil {
		return VitepressSyncReport{}, err
	}
	data, err := readAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		return VitepressSyncReport{}, err
	}
	m, err := parseJSONMap(data)
	if err != nil || m == nil {
		return VitepressSyncReport{}, errors.New("VitePress sync returned no report")
	}
	return ParseVitepressSyncReport(m), nil
}

func (c *Client) SearchKnowledgeBase(ctx context.Context, kbID, query, sourceID, modality string, limit int) (KnowledgeSearchResponse, error) {
	body := map[string]any{"query": strings.TrimSpace(query)}
	if strings.TrimSpace(sourceID) != "" {
		body["source_id"] = strings.TrimSpace(sourceID)
	}
	if strings.TrimSpace(modality) != "" {
		body["modality"] = strings.TrimSpace(modality)
	}
	if limit > 0 {
		body["limit"] = limit
	}
	v, err := c.post(ctx, kbPath(pathEsc(kbID)+"/search"), body)
	if err != nil {
		return KnowledgeSearchResponse{}, err
	}
	m := asMap(v)
	if m == nil {
		return KnowledgeSearchResponse{}, errors.New("knowledge search returned no results")
	}
	return ParseKnowledgeSearchResponse(m), nil
}

// --- Drive ---

func (c *Client) driveURL(requestPath string, query url.Values) string {
	base := strings.TrimRight(c.DriveBaseURL(), "/")
	if len(query) > 0 {
		return base + requestPath + "?" + query.Encode()
	}
	return base + requestPath
}

// ListDriveFiles lists the account's drive files, newest first.
func (c *Client) ListDriveFiles(ctx context.Context, query string, offset, take int) ([]DriveFile, error) {
	if take <= 0 {
		take = 40
	}
	params := url.Values{}
	params.Set("offset", intString(offset))
	params.Set("take", intString(take))
	params.Set("order_desc", "true")
	if s := strings.TrimSpace(query); s != "" {
		params.Set("query", s)
	}
	resp, err := c.rawRequest(ctx, "GET", c.driveURL("/files/me", params), nil, nil, requestOptions{})
	if err != nil {
		return nil, err
	}
	data, err := readAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		return nil, err
	}
	list, err := parseJSONList(data)
	if err != nil {
		return nil, errors.New("invalid file-list response")
	}
	var out []DriveFile
	for _, item := range list {
		if f := ParseDriveFile(item); f != nil {
			out = append(out, *f)
		}
	}
	return out, nil
}

// DriveFileInfo reads one drive file's metadata by id.
func (c *Client) DriveFileInfo(ctx context.Context, fileID string) (DriveFile, error) {
	id := strings.TrimSpace(fileID)
	if id == "" {
		return DriveFile{}, errors.New("a file id is required")
	}
	resp, err := c.rawRequest(ctx, "GET", c.driveURL("/files/"+pathEsc(id)+"/info", nil), nil, nil, requestOptions{})
	if err != nil {
		return DriveFile{}, err
	}
	data, err := readAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		return DriveFile{}, err
	}
	m, err := parseJSONMap(data)
	if err != nil || m == nil {
		return DriveFile{}, errors.New("invalid file-info response")
	}
	f := ParseDriveFile(m)
	if f == nil {
		return DriveFile{}, errors.New("invalid file-info response")
	}
	return *f, nil
}

// DriveFileURL is the URL a drive file is served from; it is behind the
// account, so whoever fetches it supplies the bearer token.
func (c *Client) DriveFileURL(fileID string) string {
	base := strings.TrimRight(c.DriveBaseURL(), "/")
	return base + "/files/" + pathEsc(fileID)
}

func intString(n int) string {
	// local helper avoiding strconv import here
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var buf [20]byte
	i := len(buf)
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
