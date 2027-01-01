package ui

import (
	"context"
	"time"

	"snya/internal/app/store"
	"snya/internal/network"
	"snya/internal/personad"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// runAsync performs an operation off the main thread and reports its outcome.
func (a *App) runAsync(fn func() error, success string) {
	go func() {
		err := fn()
		a.post(func() {
			if err != nil {
				a.notify(iui.ToneDanger, network.ErrorMessage(err))
				return
			}
			if success != "" {
				a.notify(iui.ToneSuccess, success)
			}
		})
	}()
}

func (a *App) generalTab(c *ui.Context) {
	a.ensureAuthChecked()
	a.ensurePersonadChecked()
	settingsColumn(c, func() {
		// Account.
		settingsSection(loc("account"), func() {
			snyaCard(func() {
				ui.Dynamic(func() {
					auth := a.authSig.Get()
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(12))).Children(func() {
						var user *network.User
						if auth.Status == AuthSignedIn {
							u := auth.User
							user = &u
						}
						accountAvatar(user, 40)
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2)).Children(func() {
							if user != nil {
								ui.Text(user.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Bold)))
								if user.Handle != "" {
									ui.Text("@" + user.Handle).Style(smallStyle())
								}
							} else {
								ui.Text(loc("notSignedIn")).Style(bodyStyle())
							}
						})
						if auth.Status == AuthChecking || auth.Status == AuthSigningIn {
							spinner("Checking session")
						} else if user != nil {
							iui.ButtonQuiet(loc("signOut"), iui.ButtonOptions{OnClick: a.signOut})
						}
					})
					if auth.Status != AuthSignedIn && auth.Status != AuthSigningIn {
						a.signInPanel(c)
					}
				})
			})
		})

		// Local daemon.
		settingsSection("Local daemon", func() {
			a.personadCard(c)
		})

		// Server URL.
		settingsSection(loc("server"), func() {
			prefs := a.prefs.Peek()
			urlSig := ui.NewSignal(prefs.Server)
			snyaCard(func() {
				ui.Text(loc("personalityServerUrl")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				ui.Text(loc("personalityServerDescription")).Style(smallStyle())
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Box().Style(s.Of(s.Grow(1), s.MinWidth(0))).Children(func() {
						iui.TextField(urlSig, iui.FieldOptions{Placeholder: "https://api.solian.app", Label: loc("personalityServerUrl")})
					})
					iui.ButtonPrimary(loc("save"), iui.ButtonOptions{OnClick: func() {
						next := trimSpace(urlSig.Peek())
						if next == "" {
							next = network.DefaultServer
						}
						a.prefs.Update(func(p *store.Preferences) { p.Server = trimRightSlash(next) })
						a.client.Server = trimRightSlash(next)
						if authSvc, ok := a.auth.(*network.AuthService); ok {
							authSvc.BaseURL = trimRightSlash(next)
						}
						a.invalidate("agents")
						a.invalidate("conversations")
						a.notify(iui.ToneSuccess, loc("settingsSaved"))
					}})
				})
			})
		})

		// Notifications.
		settingsSection(loc("notifications"), func() { notificationPrefsCard(c, a) })

		// Personalization (signed in only).
		if a.authSig.Get().Status == AuthSignedIn {
			settingsSection(loc("personalization"), func() { personalizationCard(c, a) })
		}

		// Server tools.
		settingsSection(loc("serverTools"), func() { serverToolsCard(c, a) })

		if a.authSig.Get().Status == AuthSignedIn {
			settingsSection(loc("externalConnectors"), func() { connectorsCard(c, a) })
			settingsSection(loc("searchProvider"), func() { searchProviderCard(c, a) })
		}

		// Language.
		settingsSection(loc("language"), func() { languageCard(c, a) })

		// Plugins.
		settingsSection(loc("plugins"), func() { pluginsCard(c, a) })

		// Updates.
		settingsSection(loc("updates"), func() { updatesCard(c, a) })

		// MCP connections.
		settingsSection(loc("connections"), func() { a.mcpSection(c) })

		// Advanced.
		settingsSection(loc("advanced"), func() { advancedCard(c, a) })
	})
}

func trimRightSlash(s string) string {
	out := s
	for len(out) > 0 && out[len(out)-1] == '/' {
		out = out[:len(out)-1]
	}
	return out
}

// --- Local daemon ---

func (a *App) personadCard(c *ui.Context) {
	busy := ui.NewSignal(false)
	apiBase := ui.NewSignal("")
	deviceGrpc := ui.NewSignal("")
	deviceName := ui.NewSignal("")
	syncedKey := ""
	ui.Effect(func() {
		p := a.personadSig.Get()
		if p == nil {
			return
		}
		key := p.Listen + "|" + p.Status.DeviceID + "|" + p.Status.APIBase
		if key == syncedKey {
			return
		}
		syncedKey = key
		c.Post(func() {
			apiBase.Set(p.Status.APIBase)
			deviceGrpc.Set(p.Status.DeviceGrpc)
			deviceName.Set(p.Status.DeviceName)
		})
	})
	run := func(fn func() error, onDone func()) {
		if busy.Peek() {
			return
		}
		busy.Set(true)
		go func() {
			err := fn()
			a.post(func() {
				busy.Set(false)
				if err != nil {
					a.notify(iui.ToneDanger, "personad: "+err.Error())
				} else if onDone != nil {
					onDone()
				}
			})
		}()
	}
	snyaCard(func() {
		ui.Dynamic(func() {
			probe := a.personadSig.Get()
			loading := a.personadLoading.Get()
			ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween))).Children(func() {
				ui.Text("Local daemon (personad)").Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				iui.IconButton(loc("refresh"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
					Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: a.refreshPersonad,
				})
			})
			if loading && probe == nil {
				ui.Text(loc("checkingServer") + "…").Style(smallStyle())
				return
			}
			if probe == nil {
				ui.Text(loc("personadNotFound")).Style(smallStyle())
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(8))).Children(func() {
					iui.ButtonPrimary(loc("startDaemon"), iui.ButtonOptions{Disabled: busy.Get(), OnClick: func() {
						run(func() error {
							if !personad.StartLocal() {
								return errPersonadStart
							}
							time.Sleep(2 * time.Second)
							a.refreshPersonad()
							return nil
						}, nil)
					}})
					iui.Button(loc("installBackgroundService"), iui.ButtonOptions{Disabled: busy.Get(), OnClick: func() {
						run(func() error {
							msg, err := personad.InstallService()
							if err != nil {
								return err
							}
							time.Sleep(2 * time.Second)
							a.refreshPersonad()
							a.post(func() {
								if msg != "" {
									a.notify(iui.ToneSuccess, msg)
								}
							})
							return nil
						}, nil)
					}})
					iui.ButtonQuiet(loc("checkAgain"), iui.ButtonOptions{OnClick: a.refreshPersonad})
				})
				return
			}
			st := probe.Status
			device := st.DeviceName
			if device == "" {
				device = loc("unnamedDevice")
			}
			state := "unpaired"
			if st.Connected {
				state = "connected"
			} else if st.Paired {
				state = "offline"
			}
			ui.Text(device + " · " + state + " · " + itoa(len(st.Tools)) + " tools").Style(bodyStyle())
			if st.DeviceID != "" {
				ui.Text("Device " + st.DeviceID + " · v" + st.Version).Style(smallStyle())
			}
			if len(st.Providers) > 0 {
				ui.Text("Providers: " + joinStrings(st.Providers, ", ")).Style(smallStyle())
			}
			if st.LastError != "" {
				errorNote(st.LastError)
			}
			if !st.Paired {
				if st.PairCode != "" {
					ui.Text("Pairing code").Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					ui.Text(st.PairCode).Style(s.Of(titleStyle(22), s.Font(snyaMono)))
					ui.Text(loc("pairCodeDescription")).Style(smallStyle())
					iui.ButtonPrimary(loc("approvePairing"), iui.ButtonOptions{
						Disabled: busy.Get(),
						OnClick: func() {
							code := trimSpace(st.PairCode)
							if code == "" {
								return
							}
							run(func() error {
								if err := a.client.ApproveDevicePairing(context.Background(), code); err != nil {
									return err
								}
								time.Sleep(3 * time.Second)
								a.refreshPersonad()
								return nil
							}, func() { a.notify(iui.ToneSuccess, "Pairing approved") })
						},
					})
				}
				ui.Text(loc("personaServerForDaemon")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				iui.TextField(apiBase, iui.FieldOptions{Label: "API base URL", Placeholder: "http://localhost:8090/api"})
				iui.TextField(deviceGrpc, iui.FieldOptions{Label: "Device gRPC address", Placeholder: "127.0.0.1:9096"})
				iui.TextField(deviceName, iui.FieldOptions{Label: "Device name"})
				iui.Button(loc("saveAndPair"), iui.ButtonOptions{
					Disabled: busy.Get(),
					OnClick: func() {
						run(func() error {
							_, err := personad.PatchConfig(context.Background(), probe, map[string]any{
								"api_base": trimSpace(apiBase.Peek()), "device_grpc": trimSpace(deviceGrpc.Peek()), "device_name": trimSpace(deviceName.Peek()),
							})
							if err == nil {
								a.refreshPersonad()
							}
							return err
						}, nil)
					},
				})
			} else {
				ui.Text("Requests go through the daemon (" + probe.BaseURL() + "/persona).").Style(smallStyle())
				iui.Button(loc("unpairDevice"), iui.ButtonOptions{
					Disabled: busy.Get(),
					OnClick: func() {
						run(func() error {
							_, err := personad.PatchConfig(context.Background(), probe, map[string]any{"unpair": true})
							if err == nil {
								a.refreshPersonad()
							}
							return err
						}, nil)
					},
				})
			}
		})
	})
}

var errPersonadStart = &simpleError{"Could not start personad. Install the binary (or set PERSONAD_BIN) on desktop, or use the native host on mobile."}

func joinStrings(items []string, sep string) string {
	out := ""
	for i, it := range items {
		if i > 0 {
			out += sep
		}
		out += it
	}
	return out
}

// --- Notification preferences ---

func notificationPrefsCard(c *ui.Context, a *App) {
	res := newSharedAsync(c, a, []string{"notification_prefs"}, a.client.NotificationPreference)
	snyaCard(func() {
		ui.Dynamic(func() {
			if msg := res.Err.Get(); msg != "" {
				errorNote(msg)
				iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { res.reload() }})
				return
			}
			if res.Busy.Get() && !res.Loaded.Get() {
				spinner("Loading")
				return
			}
			pref := res.Val.Get()
			enabled := ui.NewSignal(pref.Enabled)
			watchChange(enabled, func(now, prev bool) {
				if now == prev {
					return
				}
				go func() {
					val := now
					_, err := a.client.SetNotificationPreference(context.Background(), &val, nil)
					a.post(func() {
						if err != nil {
							a.notify(iui.ToneDanger, network.ErrorMessage(err))
						}
						a.invalidate("notification_prefs")
						a.invalidate("inbox")
					})
				}()
			})
			toggleRow(loc("agentNotifications"), loc("agentNotificationsDescription"), enabled, nil)
			priorities := []string{"info", "attention", "urgent"}
			selected := ui.NewSignal(pref.MinPriority)
			if !containsString(priorities, pref.MinPriority) {
				selected = ui.NewSignal("info")
			}
			nameFn := func(p string) string {
				switch p {
				case "urgent":
					return loc("priorityUrgent")
				case "attention":
					return loc("priorityAttention")
				}
				return loc("priorityInfo")
			}
			watchChange(selected, func(now, prev string) {
				if now == prev {
					return
				}
				go func() {
					v := now
					_, err := a.client.SetNotificationPreference(context.Background(), nil, &v)
					a.post(func() {
						if err != nil {
							a.notify(iui.ToneDanger, network.ErrorMessage(err))
						}
						a.invalidate("notification_prefs")
					})
				}()
			})
			settingRow(loc("notificationMinPriority"), "", func() {
				iui.SelectNamed(selected, priorities, nameFn, iui.SelectOptions{Disabled: !pref.Enabled, Size: iui.FieldSmall})
			})
		})
	})
}

// --- Personalization ---

func personalizationCard(c *ui.Context, a *App) {
	res := newSharedAsync(c, a, []string{"personalization"}, a.client.PersonalizationPreference)
	snyaCard(func() {
		ui.Dynamic(func() {
			if msg := res.Err.Get(); msg != "" {
				errorNote(msg)
				iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { res.reload() }})
				return
			}
			if res.Busy.Get() && !res.Loaded.Get() {
				spinner("Loading")
				return
			}
			pref := res.Val.Get()
			save := func(enabled, posts, chats, email *bool) {
				go func() {
					_, err := a.client.SetPersonalizationPreference(context.Background(), enabled, posts, chats, email)
					a.post(func() {
						if err != nil {
							a.notify(iui.ToneDanger, network.ErrorMessage(err))
						}
						a.invalidate("personalization")
					})
				}()
			}
			master := ui.NewSignal(pref.PersonalizationEnabled)
			watchChange(master, func(now, prev bool) {
				if now != prev {
					v := now
					save(&v, nil, nil, nil)
				}
			})
			toggleRow(loc("personalizationToggle"), loc("personalizationDescription"), master, nil)
			if pref.PersonalizationEnabled {
				sub := ui.Column().Style(s.Of(s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(14), s.Padding(10, 12), s.Gap(8)))
				sub.Children(func() {
					buildToggle := func(titleKey, descKey string, initial bool, onSave func(bool)) {
						sig := ui.NewSignal(initial)
						watchChange(sig, func(now, prev bool) {
							if now != prev {
								onSave(now)
							}
						})
						toggleRow(loc(titleKey), loc(descKey), sig, nil)
					}
					buildToggle("personalizationPosts", "personalizationPostsDesc", pref.AllowPosts, func(v bool) { b := v; save(nil, &b, nil, nil) })
					buildToggle("personalizationChats", "personalizationChatsDesc", pref.AllowChats, func(v bool) { b := v; save(nil, nil, &b, nil) })
					buildToggle("personalizationEmail", "personalizationEmailDesc", pref.AllowEmail, func(v bool) { b := v; save(nil, nil, nil, &b) })
				})
			}
		})
	})
}

// --- Language ---

func languageCard(c *ui.Context, a *App) {
	prefs := a.prefs.Peek()
	selected := ui.NewSignal(store.NormalizeLanguage(prefs.Language))
	options := []string{"", "en", "zh-Hans"}
	nameFn := func(tag string) string {
		switch tag {
		case "en":
			return "English (US)"
		case "zh-Hans":
			return "简体中文"
		}
		return loc("displayLanguageSystem")
	}
	watchChange(selected, func(now, prev string) {
		if now == prev {
			return
		}
		a.prefs.Update(func(p *store.Preferences) { p.Language = now })
		if a.prefs.Applier != nil {
			a.prefs.Applier(now)
		}
	})
	snyaCard(func() {
		settingRow(loc("displayLanguage"), loc("displayLanguageDescription"), func() {
			iui.SelectNamed(selected, options, nameFn, iui.SelectOptions{Size: iui.FieldSmall})
		})
	})
}

// --- Advanced ---

func advancedCard(c *ui.Context, a *App) {
	prefs := a.prefs.Peek()
	enabled := ui.NewSignal(prefs.ShowAdvancedDiagnostics)
	watchChange(enabled, func(now, prev bool) {
		if now != prev {
			a.prefs.Update(func(p *store.Preferences) { p.ShowAdvancedDiagnostics = now })
		}
	})
	snyaCard(func() {
		toggleRow(loc("showAdvancedDiagnostics"), loc("showAdvancedDiagnosticsDescription"), enabled, nil)
	})
}

// --- Updates ---

func updatesCard(c *ui.Context, a *App) {
	prefs := a.prefs.Peek()
	enabled := ui.NewSignal(prefs.UpdateChecks)
	watchChange(enabled, func(now, prev bool) {
		if now != prev {
			a.prefs.Update(func(p *store.Preferences) { p.UpdateChecks = now })
		}
	})
	snyaCard(func() {
		toggleRow(loc("updateChecksOnLaunch"), loc("updateChecksOnLaunchDescription"), enabled, nil)
		settingRow(loc("checkForUpdates"), locf("installedVersion", map[string]any{"version": a.version}), func() {
			iui.IconButton(loc("checkForUpdates"), iui.GlyphIcon(icons.MaterialChevronRight), iui.ButtonOptions{
				Kind: iui.KindQuiet, OnClick: func() { a.checkForUpdates() },
			})
		})
	})
}

var _ = personad.RuntimePath
