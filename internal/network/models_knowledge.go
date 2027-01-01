package network

import "time"

type KnowledgeSyncConfig struct {
	Kind            string
	URL             string
	Path            string
	SiteURL         string
	PathPrefix      string
	Limit           int
	IntervalSeconds int
	Enabled         bool
}

func (c KnowledgeSyncConfig) IsLocal() bool { return c.Path != "" }

func (c KnowledgeSyncConfig) WithEnabled(v bool) KnowledgeSyncConfig {
	c.Enabled = v
	return c
}

func ParseKnowledgeSyncConfig(m map[string]any) KnowledgeSyncConfig {
	kind := str(m["kind"])
	if kind == "" {
		kind = "vitepress"
	}
	limit := intVal(m["limit"])
	if limit <= 0 {
		limit = 200
	}
	interval := intVal(m["interval_seconds"])
	if interval <= 0 {
		interval = 3600
	}
	enabled := true
	if raw, ok := m["enabled"].(bool); ok {
		enabled = raw
	}
	return KnowledgeSyncConfig{
		Kind: kind, URL: str(m["url"]), Path: str(m["path"]), SiteURL: str(m["site_url"]),
		PathPrefix: str(m["path_prefix"]), Limit: limit, IntervalSeconds: interval, Enabled: enabled,
	}
}

func (c KnowledgeSyncConfig) ToMap() map[string]any {
	kind := c.Kind
	if kind == "" {
		kind = "vitepress"
	}
	m := map[string]any{"kind": kind, "enabled": c.Enabled}
	if c.URL != "" {
		m["url"] = c.URL
	}
	if c.Path != "" {
		m["path"] = c.Path
	}
	if c.SiteURL != "" {
		m["site_url"] = c.SiteURL
	}
	if c.PathPrefix != "" {
		m["path_prefix"] = c.PathPrefix
	}
	if c.Limit > 0 {
		m["limit"] = c.Limit
	}
	if c.IntervalSeconds > 0 {
		m["interval_seconds"] = c.IntervalSeconds
	}
	return m
}

type KnowledgeBase struct {
	ID             string
	AccountID      string
	Name           string
	Description    string
	EmbeddingModel string
	IsPublic       bool
	SyncConfig     *KnowledgeSyncConfig
	LastSyncedAt   *time.Time
	NextSyncAt     *time.Time
	LastSyncError  string
	CreatedAt      *time.Time
	UpdatedAt      *time.Time
}

func ParseKnowledgeBase(m map[string]any) KnowledgeBase {
	kb := KnowledgeBase{
		ID: str(m["id"]), AccountID: str(m["account_id"]), Name: str(m["name"]),
		Description: str(m["description"]), EmbeddingModel: str(m["embedding_model"]),
		IsPublic: boolVal(m["is_public"]), LastSyncedAt: timePtr(m["last_synced_at"]),
		NextSyncAt: timePtr(m["next_sync_at"]), LastSyncError: str(m["last_sync_error"]),
		CreatedAt: timePtr(m["created_at"]), UpdatedAt: timePtr(m["updated_at"]),
	}
	if s := mapVal(m["sync_config"]); s != nil {
		cfg := ParseKnowledgeSyncConfig(s)
		kb.SyncConfig = &cfg
	}
	return kb
}

type KnowledgeSourceVersion struct {
	ID          string
	SourceID    string
	Version     int
	DriveFileID string
	FileName    string
	MimeType    string
	Size        int
	ContentHash string
	Status      string
	Error       string
	ReadyAt     *time.Time
	CreatedAt   *time.Time
	UpdatedAt   *time.Time
}

func ParseKnowledgeSourceVersion(m map[string]any) KnowledgeSourceVersion {
	return KnowledgeSourceVersion{
		ID: str(m["id"]), SourceID: str(m["source_id"]), Version: intVal(m["version"]),
		DriveFileID: str(m["drive_file_id"]), FileName: str(m["file_name"]), MimeType: str(m["mime_type"]),
		Size: intVal(m["size"]), ContentHash: str(m["content_hash"]), Status: str(m["status"]),
		Error: str(m["error"]), ReadyAt: timePtr(m["ready_at"]), CreatedAt: timePtr(m["created_at"]), UpdatedAt: timePtr(m["updated_at"]),
	}
}

type KnowledgeSource struct {
	ID               string
	KBID             string
	Title            string
	SourceType       string
	Origin           string
	SourceURL        string
	CurrentVersionID string
	Status           string
	Version          int
	Error            string
	CreatedAt        *time.Time
	UpdatedAt        *time.Time
}

func (s KnowledgeSource) IsVitePress() bool { return s.Origin == "vitepress" }
func (s KnowledgeSource) IsActiveIngest() bool {
	return s.Status == "queued" || s.Status == "processing"
}

func ParseKnowledgeSource(m map[string]any) KnowledgeSource {
	return KnowledgeSource{
		ID: str(m["id"]), KBID: str(m["kb_id"]), Title: str(m["title"]), SourceType: str(m["source_type"]),
		Origin: str(m["origin"]), SourceURL: str(m["source_url"]), CurrentVersionID: str(m["current_version_id"]),
		Status: str(m["status"]), Version: intVal(m["version"]), Error: str(m["error"]),
		CreatedAt: timePtr(m["created_at"]), UpdatedAt: timePtr(m["updated_at"]),
	}
}

type KnowledgeSourceDetail struct {
	Source   KnowledgeSource
	Versions []KnowledgeSourceVersion
}

func ParseKnowledgeSourceDetail(m map[string]any) KnowledgeSourceDetail {
	d := KnowledgeSourceDetail{Source: ParseKnowledgeSource(m)}
	for _, item := range listVal(m["versions"]) {
		if v := mapVal(item); v != nil {
			d.Versions = append(d.Versions, ParseKnowledgeSourceVersion(v))
		}
	}
	return d
}

type KnowledgeSearchResult struct {
	ChunkID         string
	SourceID        string
	SourceTitle     string
	SourceURL       string
	ArtifactID      string
	HeadingPath     string
	Anchor          string
	PageOrTimestamp string
	Modality        string
	Excerpt         string
	HasImage        bool
	Score           float64
}

type KnowledgeSearchResponse struct {
	KnowledgeBaseID string
	Query           string
	Results         []KnowledgeSearchResult
	VectorSearch    bool
	Warning         string
}

func ParseKnowledgeSearchResponse(m map[string]any) KnowledgeSearchResponse {
	r := KnowledgeSearchResponse{
		KnowledgeBaseID: str(m["knowledge_base_id"]), Query: str(m["query"]),
		VectorSearch: true, Warning: str(m["warning"]),
	}
	if raw, ok := m["vector_search"].(bool); ok {
		r.VectorSearch = raw
	}
	for _, item := range listVal(m["results"]) {
		if x := mapVal(item); x != nil {
			score, _ := floatVal(x["score"])
			r.Results = append(r.Results, KnowledgeSearchResult{
				ChunkID: str(x["chunk_id"]), SourceID: str(x["source_id"]), SourceTitle: str(x["source_title"]),
				SourceURL: str(x["source_url"]), ArtifactID: str(x["artifact_id"]), HeadingPath: str(x["heading_path"]),
				Anchor: str(x["anchor"]), PageOrTimestamp: str(x["page_or_timestamp"]), Modality: str(x["modality"]),
				Excerpt: str(x["excerpt"]), HasImage: boolVal(x["has_image"]), Score: score,
			})
		}
	}
	return r
}

type VitepressSyncFailure struct {
	URL   string
	Path  string
	Error string
}

func (f VitepressSyncFailure) Label() string {
	if f.Path != "" {
		return f.Path
	}
	return f.URL
}

type VitepressSyncReport struct {
	KnowledgeBaseID string
	URL             string
	Path            string
	PathPrefix      string
	Discovered      int
	Processed       int
	Created         int
	Updated         int
	Unchanged       int
	Failed          []VitepressSyncFailure
	LimitReached    bool
}

func ParseVitepressSyncReport(m map[string]any) VitepressSyncReport {
	r := VitepressSyncReport{
		KnowledgeBaseID: str(m["knowledge_base_id"]), URL: str(m["url"]), Path: str(m["path"]),
		PathPrefix: str(m["path_prefix"]), Discovered: intVal(m["discovered"]), Processed: intVal(m["processed"]),
		Created: intVal(m["created"]), Updated: intVal(m["updated"]), Unchanged: intVal(m["unchanged"]),
		LimitReached: boolVal(m["limit_reached"]),
	}
	for _, item := range listVal(m["failed"]) {
		if f := mapVal(item); f != nil {
			r.Failed = append(r.Failed, VitepressSyncFailure{URL: str(f["url"]), Path: str(f["path"]), Error: str(f["error"])})
		}
	}
	return r
}
