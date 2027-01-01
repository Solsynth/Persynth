package ui

import (
	"context"
	"fmt"
	"net/url"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf"
	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

func knowledgeIngestLabel(status string) string {
	switch status {
	case "queued":
		return loc("ingestQueued")
	case "processing":
		return loc("ingestProcessing")
	case "ready":
		return loc("ingestReady")
	case "failed":
		return loc("ingestFailed")
	case "duplicate":
		return loc("ingestDuplicate")
	case "superseded":
		return loc("ingestSuperseded")
	}
	return status
}

func knowledgeSourceTypeLabel(sourceType string) string {
	switch strings.ToLower(trimSpace(sourceType)) {
	case "markdown":
		return loc("sourceTypeMarkdown")
	case "text":
		return loc("sourceTypeText")
	case "code":
		return loc("sourceTypeCode")
	case "image":
		return loc("sourceTypeImage")
	}
	if trimSpace(sourceType) == "" {
		return "—"
	}
	return sourceType
}

func knowledgeOriginLabel(origin string) string {
	if origin == "vitepress" {
		return loc("sourceOriginVitepress")
	}
	return loc("sourceOriginDrive")
}

func knowledgeDisplayURL(raw string) string {
	text := trimSpace(raw)
	if text == "" {
		return ""
	}
	u, err := url.Parse(text)
	if err != nil || u.Host == "" {
		return text
	}
	path := u.Path
	if path == "/" {
		path = ""
	}
	return u.Host + path
}

func formatKnowledgeBytes(bytes int) string {
	if bytes <= 0 {
		return ""
	}
	if bytes < 1024 {
		return fmt.Sprintf("%d B", bytes)
	}
	units := []string{"KB", "MB", "GB"}
	value := float64(bytes)
	unit := -1
	for {
		value /= 1024
		unit++
		if value < 1024 || unit >= len(units)-1 {
			break
		}
	}
	if value >= 10 {
		return fmt.Sprintf("%.0f %s", value, units[unit])
	}
	return fmt.Sprintf("%.1f %s", value, units[unit])
}

func knowledgeContentTypeForExtension(ext string) string {
	switch strings.ToLower(ext) {
	case "md", "markdown":
		return "text/markdown"
	case "txt", "log", "csv", "yaml", "yml", "toml", "json", "go", "py", "js", "ts", "tsx", "jsx", "rs", "java", "kt", "c", "h", "cpp", "cs", "rb", "php", "sh", "sql", "html", "css":
		return "text/plain"
	case "png":
		return "image/png"
	case "jpg", "jpeg":
		return "image/jpeg"
	case "gif":
		return "image/gif"
	case "webp":
		return "image/webp"
	case "avif":
		return "image/avif"
	case "bmp":
		return "image/bmp"
	case "tif", "tiff":
		return "image/tiff"
	case "heic":
		return "image/heic"
	case "heif":
		return "image/heif"
	case "svg":
		return "image/svg+xml"
	}
	return ""
}

func knowledgeDriveFileIcon(mime string) rune {
	m := strings.ToLower(mime)
	switch {
	case strings.HasPrefix(m, "image/"):
		return icons.MaterialImage
	case strings.Contains(m, "markdown") || strings.HasPrefix(m, "text/"):
		return icons.MaterialDescription
	case strings.Contains(m, "json") || strings.Contains(m, "javascript") || strings.Contains(m, "xml") || strings.Contains(m, "code"):
		return icons.MaterialCode
	}
	return icons.MaterialArticle
}

func formatSyncTime(t time.Time) string {
	return t.Local().Format("2006-01-02 15:04")
}

func (a *App) driveBrowser(query *ui.Signal[string], selected *ui.Signal[*network.DriveFile], enabled func() bool) {
	var qMu sync.Mutex
	queryText := query.Peek()
	drive := newAsync(nil, func(ctx context.Context) ([]network.DriveFile, error) {
		qMu.Lock()
		q := queryText
		qMu.Unlock()
		files, err := a.client.ListDriveFiles(ctx, q, 0, 60)
		if err != nil {
			return nil, err
		}
		out := make([]network.DriveFile, 0, len(files))
		for _, f := range files {
			if trimSpace(f.MimeType) != "" {
				out = append(out, f)
			}
		}
		return out, nil
	})
	watchChange(query, func(now, prev string) {
		qMu.Lock()
		queryText = now
		qMu.Unlock()
		drive.reload()
	})
	ui.Box().Style(s.Of(s.Width(s.Fill), s.NoShrink(true))).Children(func() {
		iui.SearchField(query, iui.SearchOptions{Placeholder: loc("sourceDriveSearch"), Label: loc("sourceDriveSearch")})
	})
	ui.Text(loc("sourceDriveFilterHint")).Style(smallStyle())
	ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(252), s.NoShrink(true))).Children(func() {
		ui.Dynamic(func() {
			if msg := drive.Err.Get(); msg != "" && !drive.Loaded.Get() {
				responseError(msg, func() { drive.reload() })
				return
			}
			if drive.Busy.Get() && !drive.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			files := drive.Val.Get()
			if len(files) == 0 {
				msg := loc("sourceDriveEmpty")
				if q := trimSpace(query.Get()); q != "" {
					msg = locf("nothingMatches", map[string]any{"query": q})
				}
				emptyNote(msg)
				return
			}
			scroll := ui.ScrollView()
			scroll.Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
			scroll.Children(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(4)))
				col.Children(func() {
					cur := selected.Get()
					for _, f := range files {
						file := f
						isSel := cur != nil && cur.ID == file.ID
						bg := snyaSurfaceLow
						if isSel {
							bg = snyaPrimaryCont
						}
						row := ui.Row().Style(s.Of(
							s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8),
							s.Background(bg), s.Radius(12), s.Padding(8, 10),
							s.Hover(s.Background(snyaSurfaceHigh)),
						))
						if enabled == nil || enabled() {
							row.OnClick(func() {
								if enabled != nil && !enabled() {
									return
								}
								fcopy := file
								selected.Set(&fcopy)
							})
						}
						row.Children(func() {
							iui.GlyphIcon(knowledgeDriveFileIcon(file.MimeType)).Element(18).Style(s.TextColor(snyaOnVariant))
							ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
								ui.Text(file.DisplayName()).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.NoWrap(true), s.MaxLines(1)))
								var meta []string
								if file.MimeType != "" {
									meta = append(meta, file.MimeType)
								}
								if file.ByteSize != nil && *file.ByteSize > 0 {
									meta = append(meta, formatKnowledgeBytes(*file.ByteSize))
								}
								if len(meta) > 0 {
									ui.Text(strings.Join(meta, " · ")).Style(smallStyle())
								}
							})
							if isSel {
								iui.GlyphIcon(icons.MaterialCheckCircle).Element(18).Style(s.TextColor(snyaOnPrimaryCont))
							}
						})
					}
				})
			})
		})
	})
}

func (a *App) knowledgeTab(c *ui.Context) {
	bases := newSharedAsync(c, a, []string{"knowledge_bases"}, a.client.ListKnowledgeBases)
	models := newSharedAsync(c, a, []string{"models"}, a.client.ListAllModels)
	selected := ui.NewSignal("")
	var srcMu sync.Mutex
	sourcesKB := ""
	sources := newAsync(c, func(ctx context.Context) ([]network.KnowledgeSource, error) {
		srcMu.Lock()
		id := sourcesKB
		srcMu.Unlock()
		if id == "" {
			return nil, nil
		}
		return a.client.ListKnowledgeSources(ctx, id)
	})
	a.watchInvalidation(c, []string{"knowledge_sources"}, sources.reload)
	watchChange(selected, func(now, prev string) {
		srcMu.Lock()
		sourcesKB = now
		srcMu.Unlock()
		sources.reload()
	})

	// Search desk state.
	searchQuery := ui.NewSignal("")
	searchBusy := ui.NewSignal(false)
	searchErr := ui.NewSignal("")
	submittedSearch := ui.NewSignal("")
	searchResult := ui.NewSignalFunc((*network.KnowledgeSearchResponse)(nil), nil)
	runSearch := func() {
		id := selected.Peek()
		query := trimSpace(searchQuery.Peek())
		if id == "" || query == "" || searchBusy.Peek() {
			return
		}
		searchBusy.Set(true)
		searchErr.Set("")
		go func() {
			res, err := a.client.SearchKnowledgeBase(context.Background(), id, query, "", "", 8)
			a.post(func() {
				searchBusy.Set(false)
				if err != nil {
					searchResult.Set(nil)
					searchErr.Set(network.ErrorMessage(err))
					return
				}
				submittedSearch.Set(query)
				searchResult.Set(&res)
			})
		}()
	}

	// --- Base editor ---
	baseOpen := ui.NewSignal(false)
	var baseEditing *network.KnowledgeBase
	bName := ui.NewSignal("")
	bDesc := ui.NewSignal("")
	bEmbedding := ui.NewSignal("")
	bPublic := ui.NewSignal(false)
	bErr := ui.NewSignal("")
	bBusy := ui.NewSignal(false)
	openBaseEditor := func(kb *network.KnowledgeBase) {
		baseEditing = kb
		bErr.Set("")
		if kb != nil {
			bName.Set(kb.Name)
			bDesc.Set(kb.Description)
			bEmbedding.Set(kb.EmbeddingModel)
			bPublic.Set(kb.IsPublic)
		} else {
			bName.Set("")
			bDesc.Set("")
			bEmbedding.Set("")
			bPublic.Set(false)
		}
		baseOpen.Set(true)
	}

	a.openModal(baseOpen, func(open *ui.Signal[bool]) {
		existing := baseEditing
		title := loc("newKnowledgeBase")
		if existing != nil {
			title = loc("editKnowledgeBase")
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: title, HeightFactor: 0.8}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					iui.TextField(bName, iui.FieldOptions{Label: loc("knowledgeBaseName")})
					iui.TextArea(bDesc, iui.FieldOptions{Label: loc("description")})
					if existing == nil {
						ids := []string{""}
						for _, m := range models.Val.Get() {
							if strings.ToLower(m.Type) == "embedding" && trimSpace(m.ID) != "" && !containsString(ids, m.ID) {
								ids = append(ids, m.ID)
							}
						}
						iui.SelectNamed(bEmbedding, ids, func(id string) string {
							if id == "" {
								return loc("embeddingModelServerDefault")
							}
							return id
						}, iui.SelectOptions{Label: loc("embeddingModel")})
						hint := loc("embeddingModelServerDefaultHint")
						if bEmbedding.Get() != "" {
							hint = loc("embeddingModelChosenHint")
						}
						ui.Text(hint).Style(smallStyle())
					} else {
						modelText := existing.EmbeddingModel
						if modelText == "" {
							modelText = loc("embeddingModelServerDefault")
						}
						ui.Text(loc("embeddingModel")).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
						ui.Text(modelText).Style(monoStyle(12))
						ui.Text(loc("embeddingModelFixed")).Style(smallStyle())
					}
					toggleRow(loc("publicKnowledgeBase"), loc("publicKnowledgeBaseDescription"), bPublic, nil)
					if msg := bErr.Get(); msg != "" {
						errorNote(msg)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: bBusy.Get(), OnClick: func() { open.Set(false) }})
						label := loc("knowledgeCreateAction")
						if existing != nil {
							label = loc("save")
						}
						iui.ButtonPrimary(label, iui.ButtonOptions{Disabled: bBusy.Get(), OnClick: func() {
							if bBusy.Peek() {
								return
							}
							name := trimSpace(bName.Peek())
							if name == "" {
								bErr.Set(loc("knowledgeNameRequired"))
								return
							}
							desc := bDesc.Peek()
							embedding := bEmbedding.Peek()
							isPublic := bPublic.Peek()
							bBusy.Set(true)
							bErr.Set("")
							go func() {
								var err error
								if existing == nil {
									var created network.KnowledgeBase
									created, err = a.client.CreateKnowledgeBase(context.Background(), name, desc, embedding, &isPublic)
									if err == nil {
										a.post(func() { a.invalidate("knowledge_bases"); selected.Set(created.ID) })
									}
								} else {
									_, err = a.client.UpdateKnowledgeBase(context.Background(), existing.ID, name, desc, &isPublic)
									if err == nil {
										a.post(func() { a.invalidate("knowledge_bases") })
									}
								}
								a.post(func() {
									bBusy.Set(false)
									if err != nil {
										bErr.Set(network.ErrorMessage(err))
										return
									}
									open.Set(false)
								})
							}()
						}})
					})
				})
			})
		})
	})

	// --- Add source ---
	addOpen := ui.NewSignal(false)
	addTitle := ui.NewSignal("")
	addFile := ui.NewSignalFunc((*network.DriveFile)(nil), nil)
	addQuery := ui.NewSignal("")
	addErr := ui.NewSignal("")
	addBusy := ui.NewSignal(false)
	addProgress := ui.NewSignal(-1.0)
	addKBID := ""
	openAddSource := func(kbID string) {
		addKBID = kbID
		addTitle.Set("")
		addFile.Set(nil)
		addQuery.Set("")
		addErr.Set("")
		addBusy.Set(false)
		addProgress.Set(-1.0)
		addOpen.Set(true)
	}

	a.openModal(addOpen, func(open *ui.Signal[bool]) {
		kbID := addKBID
		finish := func() {
			open.Set(false)
			a.invalidate("knowledge_sources")
			a.notify(iui.ToneSuccess, loc("sourceQueued"))
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("addSource"), HeightFactor: 0.88}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
			col.Children(func() {
				ui.Text(loc("sourceAddDescription")).Style(smallStyle())
				ui.Dynamic(func() {
					if addBusy.Get() {
						iui.GlyphIcon(icons.MaterialCloudUpload).Element(18).Style(s.TextColor(snyaPrimary))
						if p := addProgress.Get(); p >= 0 {
							ui.Text(fmt.Sprintf("%d%%", int(p*100))).Style(smallStyle())
						}
						ui.Text(loc("sourceUploading")).Style(smallStyle())
					}
				})
				iui.Button(loc("sourceFromDevice"), iui.ButtonOptions{Kind: iui.KindNeutral, Disabled: addBusy.Get(), OnClick: func() {
					if addBusy.Peek() {
						return
					}
					addBusy.Set(true)
					addErr.Set("")
					addProgress.Set(0)
					go func() {
						paths, err := iuf.Dialog.Open(iuf.OpenDialogOptions{
							Title: loc("sourceFromDevice"), Multiple: false,
						})
						if err != nil || len(paths) == 0 {
							a.post(func() {
								addBusy.Set(false)
								addProgress.Set(-1)
								if err != nil {
									addErr.Set(network.ErrorMessage(err))
								}
							})
							return
						}
						path := paths[0]
						ext := strings.TrimPrefix(filepath.Ext(path), ".")
						fileID, err := a.client.UploadAttachment(context.Background(), path, knowledgeContentTypeForExtension(ext), func(sent, total int64) {
							if total > 0 {
								frac := float64(sent) / float64(total)
								a.post(func() { addProgress.Set(frac) })
							}
						})
						if err != nil {
							a.post(func() {
								addBusy.Set(false)
								addProgress.Set(-1)
								addErr.Set(network.ErrorMessage(err))
							})
							return
						}
						title := trimSpace(addTitle.Peek())
						if title == "" {
							base := filepath.Base(path)
							title = strings.TrimSuffix(base, filepath.Ext(base))
						}
						_, err = a.client.CreateKnowledgeSource(context.Background(), kbID, fileID, title, "")
						a.post(func() {
							addBusy.Set(false)
							addProgress.Set(-1)
							if err != nil {
								addErr.Set(network.ErrorMessage(err))
								return
							}
							finish()
						})
					}()
				}})
				ui.Text(loc("sourceFromDeviceDescription")).Style(smallStyle())
				ui.Text(loc("sourceFromDrive")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				a.driveBrowser(addQuery, addFile, func() bool { return !addBusy.Peek() })
				iui.TextField(addTitle, iui.FieldOptions{Label: loc("nameOptional")})
				if msg := addErr.Get(); msg != "" {
					errorNote(msg)
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: addBusy.Get(), OnClick: func() { open.Set(false) }})
					iui.ButtonPrimary(loc("addSource"), iui.ButtonOptions{Disabled: addBusy.Get() || addFile.Get() == nil, OnClick: func() {
						file := addFile.Peek()
						if file == nil || addBusy.Peek() {
							return
						}
						addBusy.Set(true)
						addErr.Set("")
						title := trimSpace(addTitle.Peek())
						again := open
						go func() {
							_, err := a.client.CreateKnowledgeSource(context.Background(), kbID, file.ID, title, "")
							a.post(func() {
								addBusy.Set(false)
								if err != nil {
									addErr.Set(network.ErrorMessage(err))
									return
								}
								again.Set(false)
								a.invalidate("knowledge_sources")
								a.notify(iui.ToneSuccess, loc("sourceQueued"))
							})
						}()
					}})
				})
			})
		})
	})

	// --- VitePress sync ---
	vsOpen := ui.NewSignal(false)
	vsMode := ui.NewSignal("url")
	vsURL := ui.NewSignal("")
	vsPath := ui.NewSignal("")
	vsSite := ui.NewSignal("")
	vsPrefix := ui.NewSignal("")
	vsLimit := ui.NewSignal("200")
	vsBusy := ui.NewSignal(false)
	vsErr := ui.NewSignal("")
	vsReport := ui.NewSignalFunc((*network.VitepressSyncReport)(nil), nil)
	vsKBID := ""
	openVitePress := func(kbID string) {
		vsKBID = kbID
		vsMode.Set("url")
		vsURL.Set("")
		vsPath.Set("")
		vsSite.Set("")
		vsPrefix.Set("")
		vsLimit.Set("200")
		vsErr.Set("")
		vsReport.Set(nil)
		vsBusy.Set(false)
		vsOpen.Set(true)
	}

	a.openModal(vsOpen, func(open *ui.Signal[bool]) {
		kbID := vsKBID
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("syncVitepress"), HeightFactor: 0.9}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					if rep := vsReport.Get(); rep != nil {
						iui.GlyphIcon(icons.MaterialCheckCircle).Element(24).Style(s.TextColor(snyaPrimary))
						ui.Text(loc("vitepressReportTitle")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
						ui.Text(loc("vitepressReportDescription")).Style(smallStyle())
						wrapRow(func() {
							iui.Chip(loc("vitepressDiscovered") + ": " + itoa(rep.Discovered))
							iui.Chip(loc("vitepressCreated") + ": " + itoa(rep.Created))
							iui.Chip(loc("vitepressUpdated") + ": " + itoa(rep.Updated))
							iui.Chip(loc("vitepressUnchanged") + ": " + itoa(rep.Unchanged))
							iui.Chip(loc("vitepressFailedCount") + ": " + itoa(len(rep.Failed)))
						})
						if rep.LimitReached {
							errorNote(loc("vitepressLimitReached"))
						}
						if len(rep.Failed) > 0 {
							ui.Text(loc("vitepressFailedPages")).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.TextColor(snyaError)))
							for _, f := range rep.Failed {
								ui.Column().Style(s.Of(s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(10), s.Padding(8, 10), s.Gap(2))).Children(func() {
									ui.Text(f.Label()).Style(monoStyle(11))
									ui.Text(f.Error).Style(s.Of(smallStyle(), s.TextColor(snyaError)))
								})
							}
						}
						ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End))).Children(func() {
							iui.ButtonPrimary(loc("done"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
						})
						return
					}
					ui.Text(loc("vitepressDescription")).Style(smallStyle())
					wrapRow(func() {
						filterChip(loc("vitepressRemote"), func() bool { return vsMode.Get() == "url" }, func() { vsMode.Set("url") })
						filterChip(loc("vitepressLocal"), func() bool { return vsMode.Get() == "path" }, func() { vsMode.Set("path") })
					})
					if vsMode.Get() == "url" {
						iui.TextField(vsURL, iui.FieldOptions{Label: loc("vitepressUrlLabel"), Placeholder: "https://kb.solsynth.dev"})
						ui.Text(loc("vitepressUrlDescription")).Style(smallStyle())
					} else {
						iui.TextField(vsPath, iui.FieldOptions{Label: loc("vitepressPathLabel"), Placeholder: "../Suki/docs"})
						ui.Text(loc("vitepressPathDescription")).Style(smallStyle())
						iui.TextField(vsSite, iui.FieldOptions{Label: loc("vitepressPublicUrl"), Placeholder: "https://kb.solsynth.dev"})
						ui.Text(loc("vitepressPublicUrlDescription")).Style(smallStyle())
					}
					iui.TextField(vsPrefix, iui.FieldOptions{Label: loc("vitepressPrefix"), Placeholder: "/en/"})
					ui.Text(loc("vitepressPrefixDescription")).Style(smallStyle())
					iui.TextField(vsLimit, iui.FieldOptions{Label: loc("vitepressLimit")})
					ui.Text(loc("vitepressLimitDescription")).Style(smallStyle())
					if vsBusy.Get() {
						wrapRow(func() {
							spinner("Syncing")
							ui.Text(loc("vitepressSyncing")).Style(smallStyle())
						})
					}
					if msg := vsErr.Get(); msg != "" {
						errorNote(msg)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: vsBusy.Get(), OnClick: func() { open.Set(false) }})
						iui.ButtonPrimary(loc("vitepressSyncAction"), iui.ButtonOptions{Disabled: vsBusy.Get(), OnClick: func() {
							if vsBusy.Peek() {
								return
							}
							mode := vsMode.Peek()
							remote := mode == "url"
							rawURL := trimSpace(vsURL.Peek())
							rawPath := trimSpace(vsPath.Peek())
							if remote && rawURL == "" {
								vsErr.Set(loc("vitepressUrlRequired"))
								return
							}
							if !remote && rawPath == "" {
								vsErr.Set(loc("vitepressPathRequired"))
								return
							}
							limit := 0
							if lt := trimSpace(vsLimit.Peek()); lt != "" {
								v, ok := atoiSafe(lt)
								if !ok || v <= 0 {
									vsErr.Set(loc("vitepressLimitInvalid"))
									return
								}
								limit = v
							}
							vsBusy.Set(true)
							vsErr.Set("")
							in := network.VitePressSyncInput{URL: rawURL, Path: rawPath, SiteURL: vsSite.Peek(), PathPrefix: vsPrefix.Peek(), Limit: limit}
							if remote {
								in.Path = ""
								in.SiteURL = ""
							}
							go func() {
								rep, err := a.client.SyncKnowledgeBaseFromVitePress(context.Background(), kbID, in)
								a.post(func() {
									vsBusy.Set(false)
									if err != nil {
										vsErr.Set(network.ErrorMessage(err))
										return
									}
									vsReport.Set(&rep)
									a.invalidate("knowledge_sources")
								})
							}()
						}})
					})
				})
			})
		})
	})

	// --- Sync schedule ---
	scOpen := ui.NewSignal(false)
	scMode := ui.NewSignal("url")
	scURL := ui.NewSignal("")
	scPath := ui.NewSignal("")
	scSite := ui.NewSignal("")
	scPrefix := ui.NewSignal("")
	scLimit := ui.NewSignal("200")
	scMinutes := ui.NewSignal("60")
	scEnabled := ui.NewSignal(true)
	scBusy := ui.NewSignal(false)
	scErr := ui.NewSignal("")
	scKBID := ""
	openSchedule := func(kb network.KnowledgeBase) {
		scKBID = kb.ID
		cfg := kb.SyncConfig
		scMode.Set("url")
		scURL.Set("")
		scPath.Set("")
		scSite.Set("")
		scPrefix.Set("")
		scLimit.Set("200")
		scMinutes.Set("60")
		scEnabled.Set(true)
		if cfg != nil {
			if cfg.IsLocal() {
				scMode.Set("path")
			}
			scURL.Set(cfg.URL)
			scPath.Set(cfg.Path)
			scSite.Set(cfg.SiteURL)
			scPrefix.Set(cfg.PathPrefix)
			if cfg.Limit > 0 {
				scLimit.Set(itoa(cfg.Limit))
			}
			interval := cfg.IntervalSeconds
			if interval <= 0 {
				interval = 3600
			}
			mins := (interval + 30) / 60
			if mins < 1 {
				mins = 1
			}
			if mins > 10080 {
				mins = 10080
			}
			scMinutes.Set(itoa(mins))
			scEnabled.Set(cfg.Enabled)
		}
		scErr.Set("")
		scBusy.Set(false)
		scOpen.Set(true)
	}

	a.openModal(scOpen, func(open *ui.Signal[bool]) {
		kbID := scKBID
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("scheduleSyncSheetTitle"), HeightFactor: 0.9}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					ui.Text(loc("scheduleSyncDescription")).Style(smallStyle())
					wrapRow(func() {
						filterChip(loc("vitepressRemote"), func() bool { return scMode.Get() == "url" }, func() { scMode.Set("url") })
						filterChip(loc("vitepressLocal"), func() bool { return scMode.Get() == "path" }, func() { scMode.Set("path") })
					})
					if scMode.Get() == "url" {
						iui.TextField(scURL, iui.FieldOptions{Label: loc("vitepressUrlLabel"), Placeholder: loc("vitepressUrlHint")})
						ui.Text(loc("vitepressUrlDescription")).Style(smallStyle())
					} else {
						iui.TextField(scPath, iui.FieldOptions{Label: loc("vitepressPathLabel"), Placeholder: loc("vitepressPathHint")})
						ui.Text(loc("vitepressPathDescription")).Style(smallStyle())
						iui.TextField(scSite, iui.FieldOptions{Label: loc("vitepressPublicUrl"), Placeholder: loc("vitepressUrlHint")})
						ui.Text(loc("vitepressPublicUrlDescription")).Style(smallStyle())
					}
					iui.TextField(scPrefix, iui.FieldOptions{Label: loc("vitepressPrefix"), Placeholder: loc("vitepressPrefixHint")})
					ui.Text(loc("vitepressPrefixDescription")).Style(smallStyle())
					iui.TextField(scLimit, iui.FieldOptions{Label: loc("vitepressLimit")})
					ui.Text(loc("vitepressLimitDescription")).Style(smallStyle())
					iui.TextField(scMinutes, iui.FieldOptions{Label: loc("syncIntervalMinutes")})
					ui.Text(loc("syncIntervalMinutesHelper")).Style(smallStyle())
					toggleRow(loc("syncEnabled"), loc("syncEnabledDescription"), scEnabled, nil)
					if msg := scErr.Get(); msg != "" {
						errorNote(msg)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: scBusy.Get(), OnClick: func() { open.Set(false) }})
						iui.ButtonPrimary(loc("save"), iui.ButtonOptions{Disabled: scBusy.Get(), OnClick: func() {
							if scBusy.Peek() {
								return
							}
							local := scMode.Peek() == "path"
							rawURL := trimSpace(scURL.Peek())
							rawPath := trimSpace(scPath.Peek())
							if !local && rawURL == "" {
								scErr.Set(loc("vitepressUrlRequired"))
								return
							}
							if local && rawPath == "" {
								scErr.Set(loc("vitepressPathRequired"))
								return
							}
							mins, ok := atoiSafe(trimSpace(scMinutes.Peek()))
							if !ok || mins < 1 {
								scErr.Set(loc("syncIntervalInvalid"))
								return
							}
							limit := 200
							if lt := trimSpace(scLimit.Peek()); lt != "" {
								v, good := atoiSafe(lt)
								if !good || v < 1 {
									scErr.Set(loc("vitepressLimitInvalid"))
									return
								}
								limit = v
							}
							cfg := network.KnowledgeSyncConfig{
								Kind: "vitepress", URL: rawURL, Path: rawPath, SiteURL: scSite.Peek(),
								PathPrefix: trimSpace(scPrefix.Peek()), Limit: limit,
								IntervalSeconds: mins * 60, Enabled: scEnabled.Peek(),
							}
							if local {
								cfg.URL = ""
								cfg.SiteURL = trimSpace(scSite.Peek())
							} else {
								cfg.Path = ""
								cfg.SiteURL = ""
							}
							scBusy.Set(true)
							scErr.Set("")
							go func() {
								_, err := a.client.SaveKnowledgeSyncConfig(context.Background(), kbID, cfg)
								a.post(func() {
									scBusy.Set(false)
									if err != nil {
										scErr.Set(network.ErrorMessage(err))
										return
									}
									open.Set(false)
									a.invalidate("knowledge_bases")
								})
							}()
						}})
					})
				})
			})
		})
	})

	// --- Source detail + replace picker ---
	sdOpen := ui.NewSignal(false)
	sdKBID := ""
	sdSource := ui.NewSignalFunc((*network.KnowledgeSource)(nil), nil)
	openSourceDetail := func(kbID string, src network.KnowledgeSource) {
		sdKBID = kbID
		srcCopy := src
		sdSource.Set(&srcCopy)
		sdOpen.Set(true)
	}

	pickOpen := ui.NewSignal(false)
	pickKBID := ""
	pickSourceID := ""
	pickSelected := ui.NewSignalFunc((*network.DriveFile)(nil), nil)
	pickQuery := ui.NewSignal("")
	pickBusy := ui.NewSignal(false)
	pickErr := ui.NewSignal("")
	openPicker := func(kbID, sourceID string) {
		pickKBID = kbID
		pickSourceID = sourceID
		pickSelected.Set(nil)
		pickQuery.Set("")
		pickErr.Set("")
		pickBusy.Set(false)
		pickOpen.Set(true)
	}

	a.openModal(pickOpen, func(open *ui.Signal[bool]) {
		kbID, sourceID := pickKBID, pickSourceID
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("replaceSourceFile"), HeightFactor: 0.82}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
			col.Children(func() {
				ui.Text(loc("replaceSourceFileHint")).Style(smallStyle())
				a.driveBrowser(pickQuery, pickSelected, func() bool { return !pickBusy.Peek() })
				if msg := pickErr.Get(); msg != "" {
					errorNote(msg)
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: pickBusy.Get(), OnClick: func() { open.Set(false) }})
					iui.ButtonPrimary(loc("sourceUseFile"), iui.ButtonOptions{Disabled: pickBusy.Get() || pickSelected.Get() == nil, OnClick: func() {
						file := pickSelected.Peek()
						if file == nil || pickBusy.Peek() {
							return
						}
						pickBusy.Set(true)
						pickErr.Set("")
						go func() {
							_, err := a.client.CreateKnowledgeSourceVersion(context.Background(), kbID, sourceID, file.ID, file.DisplayName(), "")
							a.post(func() {
								pickBusy.Set(false)
								if err != nil {
									pickErr.Set(network.ErrorMessage(err))
									return
								}
								open.Set(false)
								a.invalidate("knowledge_source_detail")
								a.invalidate("knowledge_sources")
								a.notify(iui.ToneSuccess, loc("sourceVersionQueued"))
							})
						}()
					}})
				})
			})
		})
	})

	a.openModal(sdOpen, func(open *ui.Signal[bool]) {
		src := sdSource.Get()
		kbID := sdKBID
		if src == nil {
			return
		}
		detail := newSharedAsync(nil, a, []string{"knowledge_source_detail"}, func(ctx context.Context) (network.KnowledgeSourceDetail, error) {
			return a.client.GetKnowledgeSource(ctx, kbID, src.ID)
		})
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("sourceDetails"), HeightFactor: 0.72}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(12, 18, 18, 18), s.Gap(10)))
				col.Children(func() {
					current := *src
					versions := []network.KnowledgeSourceVersion(nil)
					if msg := detail.Err.Get(); msg != "" && !detail.Loaded.Get() {
						errorNote(msg)
						iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { detail.reload() }})
						return
					}
					if detail.Loaded.Get() {
						d := detail.Val.Get()
						current = d.Source
						versions = append(versions, d.Versions...)
						sort.Slice(versions, func(i, j int) bool { return versions[i].Version > versions[j].Version })
					} else {
						centeredSpinner("Loading")
						return
					}
					ui.Text(current.Title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					wrapRow(func() {
						iui.Chip(knowledgeIngestLabel(current.Status))
						iui.Chip(knowledgeSourceTypeLabel(current.SourceType))
						iui.Chip(knowledgeOriginLabel(current.Origin))
						iui.Chip("v" + itoa(current.Version))
					})
					if current.SourceURL != "" {
						ui.Text(current.SourceURL).Style(monoStyle(11))
					}
					if trimSpace(current.Error) != "" {
						errorNote(trimSpace(current.Error))
					}
					ui.Text(loc("sourceVersions")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
					if len(versions) == 0 {
						ui.Text(loc("sourceNoVersions")).Style(smallStyle())
					}
					for _, v := range versions {
						ver := v
						isCurrent := current.CurrentVersionID != "" && current.CurrentVersionID == ver.ID
						bg := snyaSurfaceLow
						if isCurrent {
							bg = snyaSurfaceMid
						}
						ui.Column().Style(s.Of(s.Width(s.Fill), s.Background(bg), s.Radius(12), s.Padding(10, 12), s.Gap(2))).Children(func() {
							wrapRow(func() {
								iui.Chip("v" + itoa(ver.Version))
								iui.Chip(knowledgeIngestLabel(ver.Status))
								if isCurrent {
									iui.Chip(loc("sourceCurrentVersion"))
								}
							})
							var meta []string
							if ver.FileName != "" {
								meta = append(meta, ver.FileName)
							}
							if ver.Size > 0 {
								meta = append(meta, formatKnowledgeBytes(ver.Size))
							}
							if len(meta) > 0 {
								ui.Text(strings.Join(meta, " · ")).Style(smallStyle())
							}
							if trimSpace(ver.Error) != "" {
								ui.Text(trimSpace(ver.Error)).Style(s.Of(smallStyle(), s.TextColor(snyaError)))
							}
							if hash := ver.ContentHash; hash != "" {
								if len(hash) > 12 {
									hash = hash[:12]
								}
								ui.Text("sha256 " + hash).Style(monoStyle(10.5))
							}
						})
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Align(s.Center), s.Gap(8))).Children(func() {
						if current.IsVitePress() {
							ui.Text(loc("vitepressSourceUpdates")).Style(s.Of(smallStyle(), s.Grow(1)))
						} else {
							ui.Box().Style(s.Grow(1))
							iui.Button(loc("replaceSourceFile"), iui.ButtonOptions{Kind: iui.KindNeutral, OnClick: func() {
								openPicker(kbID, current.ID)
							}})
						}
						iui.ButtonQuiet(loc("close"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
					})
				})
			})
		})
	})

	// Sync card toggle handler needs current base.
	ui.DynamicOn(selected.Get, func(kbID string) {
		if kbID == "" {
			// List of knowledge bases.
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween))).Children(func() {
						sectionHeader(loc("knowledgeBases"))
						iui.Button(loc("newKnowledgeBase"), iui.ButtonOptions{Kind: iui.KindPrimary, Size: iui.SizeSmall, OnClick: func() { openBaseEditor(nil) }})
					})
					ui.Text(loc("knowledgeBasesDescription")).Style(smallStyle())
					if msg := bases.Err.Get(); msg != "" {
						responseError(msg, func() { bases.reload() })
						return
					}
					if bases.Busy.Get() && !bases.Loaded.Get() {
						centeredSpinner("Loading")
						return
					}
					list := bases.Val.Get()
					if len(list) == 0 {
						emptyNote(loc("knowledgeEmptyTitle") + "\n" + loc("knowledgeEmptyDescription"))
						return
					}
					for _, kb := range list {
						base := kb
						card := ui.Row().Style(s.Of(
							s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
							s.Background(snyaSurfaceLow), s.Radius(16), s.Padding(12), s.Hover(s.Background(snyaSurfaceHigh)),
						))
						card.OnClick(func() { selected.Set(base.ID) })
						card.Children(func() {
							ui.Box().Style(s.Of(
								s.Width(44), s.Height(44), s.Radius(12), s.Background(snyaPrimaryCont),
								s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.Center), s.NoShrink(true),
							)).Children(func() {
								iui.GlyphIcon(icons.MaterialAutoStories).Element(22).Style(s.TextColor(snyaOnPrimaryCont))
							})
							ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2)).Children(func() {
								ui.Text(base.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.NoWrap(true), s.MaxLines(1)))
								if d := trimSpace(base.Description); d != "" {
									ui.Text(d).Style(s.Of(smallStyle(), s.NoWrap(true), s.MaxLines(1)))
								}
								wrapRow(func() {
									modelLabel := trimSpace(base.EmbeddingModel)
									if modelLabel == "" {
										modelLabel = loc("embeddingModelServerDefault")
									}
									iui.Chip(modelLabel)
									if base.IsPublic {
										iui.Chip(loc("publicKnowledgeBaseBadge"))
									}
								})
							})
							iui.GlyphIcon(icons.MaterialChevronRight).Element(18).Style(s.TextColor(snyaOnVariant))
						})
					}
				})
			})
			return
		}
		// Detail view for kbID.
		ui.Dynamic(func() {
			var kb network.KnowledgeBase
			found := false
			for _, b := range bases.Val.Get() {
				if b.ID == kbID {
					kb = b
					found = true
					break
				}
			}
			if !found {
				if bases.Busy.Get() || !bases.Loaded.Get() {
					centeredSpinner("Loading")
					return
				}
				emptyNote(loc("knowledgeEmptyTitle"))
				return
			}
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(12)))
			col.Children(func() {
				// Header.
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6))).Children(func() {
					iui.IconButton(loc("back"), iui.GlyphIcon(icons.MaterialArrowBack), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { selected.Set("") },
					})
					ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
						ui.Text(kb.Name).Style(s.Of(titleStyle(18), s.NoWrap(true), s.MaxLines(1)))
						if d := trimSpace(kb.Description); d != "" {
							ui.Text(d).Style(smallStyle())
						}
					})
					iui.IconButton(loc("editKnowledgeBase"), iui.GlyphIcon(icons.MaterialEdit), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
							base := kb
							openBaseEditor(&base)
						},
					})
					iui.IconButton(loc("delete"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
							base := kb
							a.askConfirm(
								locf("deleteKnowledgeBaseConfirmation", map[string]any{"name": base.Name}),
								loc("deleteKnowledgeBaseDescription"), loc("delete"), loc("cancel"), iui.ToneDanger,
								func() {
									go func() {
										err := a.client.DeleteKnowledgeBase(context.Background(), base.ID)
										a.post(func() {
											if err != nil {
												a.notify(iui.ToneDanger, network.ErrorMessage(err))
												return
											}
											selected.Set("")
											a.invalidate("knowledge_bases")
											a.notify(iui.ToneSuccess, loc("knowledgeBaseDeleted"))
										})
									}()
								}, nil)
						},
					})
				})
				wrapRow(func() {
					modelLabel := trimSpace(kb.EmbeddingModel)
					if modelLabel == "" {
						modelLabel = loc("embeddingModelServerDefault")
					}
					iui.Chip(modelLabel)
					if kb.IsPublic {
						iui.Chip(loc("publicKnowledgeBaseBadge"))
					}
				})

				// Search desk.
				snyaCard(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						iui.GlyphIcon(icons.MaterialSearch).Element(20).Style(s.TextColor(snyaPrimary))
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
							ui.Text(loc("knowledgeSearch")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.TextColor(snyaPrimary)))
							ui.Text(loc("knowledgeSearchHint")).Style(smallStyle())
						})
					})
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						ui.Box().Style(s.Grow(1), s.MinWidth(0)).Children(func() {
							f := iui.TextField(searchQuery, iui.FieldOptions{Placeholder: loc("knowledgeSearchPlaceholder"), Label: loc("knowledgeSearchPlaceholder")})
							f.Input.OnSubmit(func() { runSearch() })
						})
						iui.ButtonPrimary(loc("knowledgeSearchAction"), iui.ButtonOptions{Disabled: searchBusy.Get(), OnClick: runSearch})
					})
					if msg := searchErr.Get(); msg != "" {
						errorNote(msg)
					}
					if res := searchResult.Get(); res != nil {
						if len(res.Results) == 0 {
							ui.Text(locf("knowledgeSearchNoResults", map[string]any{"query": submittedSearch.Get()})).Style(smallStyle())
						} else {
							ui.Text(locf("knowledgeSearchHits", map[string]any{"count": len(res.Results)})).Style(smallStyle())
							if !res.VectorSearch || trimSpace(res.Warning) != "" {
								ui.Column().Style(s.Of(s.Width(s.Fill), s.Background(snyaPrimaryCont), s.Radius(10), s.Padding(10), s.Gap(2))).Children(func() {
									ui.Text(loc("knowledgeSearchVectorDegraded")).Style(s.Of(smallStyle(), s.TextColor(snyaOnPrimaryCont)))
									if w := trimSpace(res.Warning); w != "" {
										ui.Text(w).Style(s.Of(monoStyle(10.5), s.TextColor(snyaOnPrimaryCont)))
									}
								})
							}
							for _, hit := range res.Results {
								h := hit
								ui.Column().Style(s.Of(s.Width(s.Fill), s.Background(snyaSurfaceLow), s.Radius(12), s.Padding(10, 12), s.Gap(2))).Children(func() {
									title := h.SourceTitle
									if trimSpace(title) == "" {
										title = h.SourceID
									}
									ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
									wrapRow(func() {
										if h.Modality != "" {
											iui.Chip(h.Modality)
										}
										if h.HasImage {
											iui.Chip(loc("sourceTypeImage"))
										}
										if h.PageOrTimestamp != "" {
											iui.Chip(h.PageOrTimestamp)
										}
									})
									if hp := trimSpace(h.HeadingPath); hp != "" {
										ui.Text(hp).Style(monoStyle(10.5))
									}
									ui.Text(h.Excerpt).Style(s.Of(smallStyle(), s.TextColor(snyaOnSurface), s.LineHeight(1.45)))
									if du := knowledgeDisplayURL(h.SourceURL); du != "" {
										ui.Text(du).Style(monoStyle(10.5))
									}
								})
							}
						}
					}
				})

				// Scheduled sync card.
				snyaCard(func() {
					cfg := kb.SyncConfig
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						iui.GlyphIcon(icons.MaterialCloudSync).Element(18).Style(s.TextColor(snyaPrimary))
						ui.Text(loc("scheduledSync")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1)))
						if cfg != nil {
							on := ui.NewSignal(cfg.Enabled)
							watchChange(on, func(now, prev bool) {
								if now == prev {
									return
								}
								base := kb
								cur := *cfg
								go func() {
									_, err := a.client.SaveKnowledgeSyncConfig(context.Background(), base.ID, cur.WithEnabled(now))
									a.post(func() {
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.invalidate("knowledge_bases")
									})
								}()
							})
							iui.Switch(on, iui.SwitchOptions{Label: loc("scheduledSync")})
						}
					})
					if cfg == nil {
						ui.Text(loc("scheduledSyncEmpty")).Style(smallStyle())
						iui.Button(loc("setSyncSchedule"), iui.ButtonOptions{Kind: iui.KindNeutral, Size: iui.SizeSmall, OnClick: func() {
							base := kb
							openSchedule(base)
						}})
						return
					}
					source := cfg.URL
					if cfg.IsLocal() {
						source = cfg.Path
					}
					ui.Text(source).Style(monoStyle(11))
					wrapRow(func() {
						label := loc("syncPaused")
						if cfg.Enabled {
							label = loc("syncActive")
						}
						iui.Chip(label)
						if cfg.IsLocal() {
							iui.Chip(loc("vitepressLocal"))
						} else {
							iui.Chip(loc("vitepressRemote"))
						}
						mins := (cfg.IntervalSeconds + 30) / 60
						if mins < 1 {
							mins = 1
						}
						if mins >= 60 && mins%60 == 0 {
							iui.Chip(locf("syncEveryHours", map[string]any{"count": mins / 60}))
						} else {
							iui.Chip(locf("syncEveryMinutes", map[string]any{"count": mins}))
						}
					})
					wrapRow(func() {
						ui.Column().Style(s.Gap(1)).Children(func() {
							ui.Text(loc("syncNextRun")).Style(smallStyle())
							next := loc("syncNotScheduled")
							if kb.NextSyncAt != nil {
								next = formatSyncTime(*kb.NextSyncAt)
							}
							ui.Text(next).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
						})
						ui.Column().Style(s.Gap(1)).Children(func() {
							ui.Text(loc("syncLastRun")).Style(smallStyle())
							last := loc("syncNever")
							if kb.LastSyncedAt != nil {
								last = formatSyncTime(*kb.LastSyncedAt)
							}
							ui.Text(last).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
						})
					})
					if e := trimSpace(kb.LastSyncError); e != "" {
						errorNote(e)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(6))).Children(func() {
						base := kb
						iui.ButtonQuiet(loc("editSyncSchedule"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() { openSchedule(base) }})
						iui.ButtonQuiet(loc("removeSyncSchedule"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
							a.askConfirm(loc("deleteSyncScheduleConfirmation"), loc("deleteSyncScheduleDescription"), loc("delete"), loc("cancel"), iui.ToneDanger, func() {
								go func() {
									err := a.client.DeleteKnowledgeSyncConfig(context.Background(), base.ID)
									a.post(func() {
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.invalidate("knowledge_bases")
										a.notify(iui.ToneSuccess, loc("syncScheduleRemoved"))
									})
								}()
							}, nil)
						}})
					})
				})

				// Sources.
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Box().Style(s.Grow(1)).Children(func() { sectionHeader(loc("knowledgeSources")) })
					iui.IconButton(loc("refresh"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { sources.reload() },
					})
				})
				wrapRow(func() {
					iui.Button(loc("addSource"), iui.ButtonOptions{Kind: iui.KindPrimary, Size: iui.SizeSmall, OnClick: func() { openAddSource(kb.ID) }})
					iui.Button(loc("syncVitepress"), iui.ButtonOptions{Kind: iui.KindNeutral, Size: iui.SizeSmall, OnClick: func() { openVitePress(kb.ID) }})
				})
				if msg := sources.Err.Get(); msg != "" && len(sources.Val.Get()) == 0 {
					responseError(msg, func() { sources.reload() })
					return
				}
				if sources.Busy.Get() && !sources.Loaded.Get() {
					centeredSpinner("Loading")
					return
				}
				list := sources.Val.Get()
				if len(list) == 0 {
					ui.Text(loc("knowledgeSourcesEmptyTitle")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					ui.Text(loc("knowledgeSourcesEmptyDescription")).Style(smallStyle())
					return
				}
				indexing := false
				for _, src := range list {
					if src.IsActiveIngest() {
						indexing = true
					}
				}
				if indexing {
					ui.Text(loc("knowledgeSourcesIndexingHint")).Style(smallStyle())
				}
				for _, src := range list {
					source := src
					row := ui.Row().Style(s.Of(
						s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8),
						s.Background(snyaSurfaceLow), s.Radius(14), s.Padding(10, 12), s.Hover(s.Background(snyaSurfaceHigh)),
					))
					row.OnClick(func() { openSourceDetail(kb.ID, source) })
					row.Children(func() {
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(4)).Children(func() {
							title := source.Title
							if title == "" {
								title = source.ID
							}
							ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.NoWrap(true), s.MaxLines(1)))
							wrapRow(func() {
								iui.Chip(knowledgeIngestLabel(source.Status))
								iui.Chip(knowledgeSourceTypeLabel(source.SourceType))
								iui.Chip(knowledgeOriginLabel(source.Origin))
								iui.Chip("v" + itoa(source.Version))
							})
							if e := trimSpace(source.Error); e != "" {
								ui.Text(e).Style(s.Of(smallStyle(), s.TextColor(snyaError)))
							}
							if du := knowledgeDisplayURL(source.SourceURL); du != "" {
								ui.Text(du).Style(monoStyle(10.5))
							}
						})
						iui.IconButton(loc("delete"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() {
								a.askConfirm(
									locf("deleteSourceConfirmation", map[string]any{"title": source.Title}),
									loc("deleteSourceDescription"), loc("delete"), loc("cancel"), iui.ToneDanger,
									func() {
										go func() {
											err := a.client.DeleteKnowledgeSource(context.Background(), kb.ID, source.ID)
											a.post(func() {
												if err != nil {
													a.notify(iui.ToneDanger, network.ErrorMessage(err))
													return
												}
												a.invalidate("knowledge_sources")
												a.notify(iui.ToneSuccess, loc("sourceDeleted"))
											})
										}()
									}, nil)
							},
						})
						iui.GlyphIcon(icons.MaterialChevronRight).Element(18).Style(s.TextColor(snyaOnVariant))
					})
				}
			})
		})
	})
}
