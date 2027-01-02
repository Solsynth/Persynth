package ui

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

var ledgerWindows = []struct {
	days  int
	label string
}{
	{1, "window24h"}, {7, "window7d"}, {30, "window30d"},
}

func ledgerActionLabel(action string) string {
	parts := strings.Split(action, "/")
	switch parts[0] {
	case "generation":
		return loc("actionReply")
	case "web_search":
		engine := ""
		if len(parts) > 1 {
			engine = trimSpace(parts[1])
		}
		labelKey := "actionSearch"
		if len(parts) > 2 && parts[2] == "tokens" {
			labelKey = "actionSearchTokens"
		}
		label := loc(labelKey)
		if engine != "" {
			return label + " · " + engine
		}
		return label
	default:
		if trimSpace(action) == "" {
			return loc("actionCharge")
		}
		return action
	}
}

func ledgerDimensionLabel(key string) string {
	switch key {
	case "action":
		return loc("dimensionAction")
	case "surface":
		return loc("dimensionEndpoint")
	case "device":
		return loc("dimensionDevice")
	case "ip":
		return loc("dimensionAddress")
	case "credential":
		return loc("dimensionCredential")
	}
	return key
}

func sortedUsageKeys(m map[string]network.RunUsageLimit) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func (a *App) billingTab(c *ui.Context) {
	billing := newSharedAsync(c, a, []string{"billing"}, a.client.GetBilling)
	days := ui.NewSignal(7)
	granularity := ui.NewSignal("day")
	filterKey := ui.NewSignal("")
	filterValue := ui.NewSignal("")

	// The fetch goroutines read a snapshot of the current window and filter
	// under qMu; only main-thread code writes it.
	var qMu sync.Mutex
	qDays, qGranularity, qKey, qValue := 7, "day", "", ""
	readQuery := func() (int, string, string, string) {
		qMu.Lock()
		defer qMu.Unlock()
		return qDays, qGranularity, qKey, qValue
	}
	summary := newSharedAsync(c, a, []string{"spend"}, func(ctx context.Context) (network.LedgerSummary, error) {
		d, _, _, _ := readQuery()
		return a.client.LedgerSummary(ctx, network.LedgerQuery{Days: d})
	})
	timeseries := newSharedAsync(c, a, []string{"spend"}, func(ctx context.Context) (network.BillingTimeseries, error) {
		d, g, k, v := readQuery()
		return a.client.BillingTimeseries(ctx, network.BillingTimeseriesQuery{
			Days: d, Granularity: g, Key: k, Value: v,
		})
	})
	ledger := newSharedAsync(c, a, []string{"spend"}, func(ctx context.Context) ([]network.LedgerEntry, error) {
		d, _, k, v := readQuery()
		return a.client.ListLedger(ctx, network.LedgerQuery{
			Days: d, Key: k, Value: v,
		})
	})

	setFilter := func(key, value string) {
		qMu.Lock()
		qKey, qValue = key, value
		qMu.Unlock()
		filterKey.Set(key)
		filterValue.Set(value)
		a.invalidate("spend")
	}
	setDays := func(d int) {
		qMu.Lock()
		qDays = d
		qMu.Unlock()
		days.Set(d)
		a.invalidate("spend")
	}
	setGranularity := func(g string) {
		qMu.Lock()
		qGranularity = g
		qMu.Unlock()
		granularity.Set(g)
		a.invalidate("spend")
	}

	quotaSig := ui.NewSignal("")
	quotaInit := false
	quotaBusy := ui.NewSignal(false)
	settleBusy := ui.NewSignal(false)
	// Seed the quota field once billing lands; the apply may write quotaSig.
	ui.Watch(billing.Loaded.Get, func(loaded, _ bool) {
		if loaded && !quotaInit {
			quotaInit = true
			quotaSig.Set(strings.TrimSpace(billing.Val.Peek().SpendingQuota))
		}
	})

	settingsColumn(c, func() {
		ui.Dynamic(func() {
			if msg := billing.Err.Get(); msg != "" {
				responseError(msg, func() { billing.reload() })
				return
			}
			if billing.Busy.Get() && !billing.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			b := billing.Val.Get()

			// Standing card.
			snyaCard(func() {
				accent := snyaPrimary
				glyph := icons.MaterialCheckCircle
				title := loc("billingActive")
				desc := loc("billingActiveDesc")
				if b.Blacklisted {
					accent = snyaError
					glyph = icons.MaterialBlock
					title = loc("billingSuspended")
					desc = loc("billingSuspendedDesc")
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
					iui.GlyphIcon(glyph).Element(22).Style(s.TextColor(accent))
					ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2)).Children(func() {
						ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
						ui.Text(desc).Style(smallStyle())
					})
				})
				if b.Blacklisted {
					ui.Dynamic(func() {
						iui.ButtonPrimary(loc("settleUnpaidUsage"), iui.ButtonOptions{
							Disabled: settleBusy.Get(), OnClick: func() {
								if settleBusy.Peek() {
									return
								}
								settleBusy.Set(true)
								go func() {
									err := a.client.SettleBilling(context.Background())
									a.post(func() {
										settleBusy.Set(false)
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.notify(iui.ToneSuccess, loc("usageSettled"))
										billing.reload()
									})
								}()
							},
						})
					})
				}
			})

			// Quota card.
			snyaCard(func() {
				ui.Text(loc("spendingQuota")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				ui.Text(loc("chargeWalletDescription")).Style(smallStyle())
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Box().Style(s.Grow(1), s.MinWidth(0)).Children(func() {
						iui.TextField(quotaSig, iui.FieldOptions{Placeholder: "0", Label: loc("spendingQuota")})
					})
					saved := strings.TrimSpace(b.SpendingQuota)
					ui.Dynamic(func() {
						current := trimSpace(quotaSig.Get())
						iui.ButtonPrimary(loc("saveQuota"), iui.ButtonOptions{
							Disabled: quotaBusy.Get() || current == "" || current == saved,
							OnClick: func() {
								if quotaBusy.Peek() {
									return
								}
								value := trimSpace(quotaSig.Peek())
								if value == "" {
									return
								}
								quotaBusy.Set(true)
								go func() {
									err := a.client.SaveSpendingQuota(context.Background(), value)
									a.post(func() {
										quotaBusy.Set(false)
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.notify(iui.ToneSuccess, loc("settingsSaved"))
										billing.reload()
									})
								}()
							},
						})
					})
				})
			})

			// Metered usage card.
			snyaCard(func() {
				ui.Text(loc("meteredUsage")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				if len(b.Usage.HourlyUsage) == 0 && len(b.Usage.DailyUsage) == 0 {
					ui.Text(loc("nothingMeteredToday")).Style(smallStyle())
					return
				}
				usageInterval := func(label string, values map[string]network.RunUsageLimit) {
					ui.Text(label).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.LetterSpacing(0.4), s.MarginTop(4)))
					if len(values) == 0 {
						ui.Text(loc("nothingMetered")).Style(smallStyle())
						return
					}
					for _, key := range sortedUsageKeys(values) {
						limit := values[key]
						ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(4))).Children(func() {
							ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
								ui.Text(localizeCurrency(key)).Style(s.Of(bodyStyle(), s.Grow(1)))
								right := formatAmount(limit.Used) + " " + loc("usedSuffix")
								if limit.Max != nil && *limit.Max != "" {
									right = formatAmount(limit.Used) + " / " + formatAmount(*limit.Max)
								}
								ui.Text(right).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold), s.Font(snyaMono)))
							})
							if limit.Max != nil {
								if max, ok := parseFloat(*limit.Max); ok && max > 0 {
									used, _ := parseFloat(limit.Used)
									ratio := used / max
									if ratio < 0 {
										ratio = 0
									}
									if ratio > 1 {
										ratio = 1
									}
									ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(6), s.Radius(3), s.Background(snyaSurfaceHigh))).Children(func() {
										w := float32(int(ratio*1000)) / 10
										ui.Box().Style(s.Of(s.Width(s.Percent(w)), s.Height(s.Fill), s.Radius(3), s.Background(snyaPrimary)))
									})
								}
							}
						})
					}
				}
				usageInterval(loc("thisHour"), b.Usage.HourlyUsage)
				usageInterval(loc("today"), b.Usage.DailyUsage)
			})
		})

		// Spend controls.
		sectionHeader(loc("spend"))
		wrapRow(func() {
			for _, w := range ledgerWindows {
				win := w
				filterChip(loc(win.label), func() bool { return days.Get() == win.days }, func() { setDays(win.days) })
			}
			ui.Dynamic(func() {
				if k, v := filterKey.Get(), filterValue.Get(); k != "" && v != "" {
					label := ledgerDimensionLabel(k) + ": " + v
					filterChip(label, func() bool { return true }, func() { setFilter("", "") })
				}
			})
		})

		// Breakdown.
		ui.Dynamic(func() {
			if msg := summary.Err.Get(); msg != "" {
				responseError(msg, func() { summary.reload() })
				return
			}
			if summary.Busy.Get() && !summary.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			sum := summary.Val.Get()
			snyaCard(func() {
				total := "0"
				if len(sum.ByCurrency) > 0 {
					var parts []string
					for _, b := range sum.ByCurrency {
						parts = append(parts, formatAmount(b.Amount)+" "+localizeCurrency(b.Currency))
					}
					total = strings.Join(parts, " · ")
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Text(total).Style(s.Of(s.Font(snyaMono), s.FontSize(16), s.FontWeight(s.Semibold), s.Grow(1)))
					ui.Text(locf("chargeCount", map[string]any{"count": sum.Entries})).Style(smallStyle())
				})
				if sum.Entries == 0 {
					ui.Text(loc("nothingMeteredInWindow")).Style(smallStyle())
					return
				}
				credentials := make([]network.LedgerBucket, 0, len(sum.ByCredential))
				for _, b := range sum.ByCredential {
					if b.Key != "" {
						credentials = append(credentials, b)
					}
				}
				groups := []struct {
					title string
					dim   string
					list  []network.LedgerBucket
				}{
					{loc("breakdownByAction"), "action", sum.ByAction},
					{loc("breakdownByEndpoint"), "surface", sum.BySurface},
					{loc("breakdownByDevice"), "device", sum.ByDeviceID},
					{loc("breakdownByAddress"), "ip", sum.ByClientIP},
					{loc("breakdownByCredential"), "credential", credentials},
				}
				for _, g := range groups {
					if len(g.list) == 0 {
						continue
					}
					ui.Text(g.title).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.LetterSpacing(0.4), s.MarginTop(4)))
					shown := g.list
					hidden := 0
					if len(shown) > 4 {
						hidden = len(shown) - 4
						shown = shown[:4]
					}
					for _, bucket := range shown {
						bk := bucket
						dim := g.dim
						row := ui.Row().Style(s.Of(
							s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8),
							s.Padding(6, 8), s.Radius(10), s.Hover(s.Background(snyaSurfaceHigh)),
						))
						row.OnClick(func() { setFilter(dim, bk.Key) })
						row.Children(func() {
							label := bk.Key
							if dim == "action" {
								label = ledgerActionLabel(bk.Key)
								ui.Text(label).Style(s.Of(bodyStyle(), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
							} else {
								if label == "" {
									label = loc("noneValue")
								}
								ui.Text(label).Style(s.Of(monoStyle(11), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
							}
							ui.Text(formatAmount(bk.Amount) + " " + localizeCurrency(bk.Currency)).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold), s.Font(snyaMono)))
						})
					}
					if hidden > 0 {
						ui.Text(locf("moreResults", map[string]any{"count": hidden})).Style(smallStyle())
					}
				}
			})
		})

		// Spend over time.
		sectionHeader(loc("spendTrend"))
		wrapRow(func() {
			for _, opt := range []struct{ key, label string }{
				{"hour", "granularityHour"}, {"day", "granularityDay"}, {"month", "granularityMonth"},
			} {
				o := opt
				filterChip(loc(o.label), func() bool { return granularity.Get() == o.key }, func() { setGranularity(o.key) })
			}
		})
		ui.Dynamic(func() {
			if msg := timeseries.Err.Get(); msg != "" {
				responseError(msg, func() { timeseries.reload() })
				return
			}
			if timeseries.Busy.Get() && !timeseries.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			ts := timeseries.Val.Get()
			snyaCard(func() {
				if len(ts.Buckets) == 0 {
					ui.Text(loc("nothingMeteredInWindow")).Style(smallStyle())
					return
				}
				if len(ts.Totals) > 0 {
					var parts []string
					for _, t := range ts.Totals {
						parts = append(parts, formatAmount(t.Amount)+" "+localizeCurrency(t.Currency))
					}
					ui.Text(loc("totalSpend") + ": " + strings.Join(parts, " · ")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Font(snyaMono)))
				}
				maxVal := 0.0
				values := make([]float64, len(ts.Buckets))
				for i, b := range ts.Buckets {
					v, _ := parseFloat(b.Amount)
					values[i] = v
					if v > maxVal {
						maxVal = v
					}
				}
				chart := ui.Row().Style(s.Of(
					s.Width(s.Fill), s.Height(120), s.Direction(s.Horizontal), s.Align(s.End), s.Gap(4), s.Padding(4, 8, 4, 8),
				))
				chart.Children(func() {
					step := 1
					if len(ts.Buckets) > 14 {
						step = (len(ts.Buckets) + 13) / 14
					}
					for i, bucket := range ts.Buckets {
						v := values[i]
						ratio := 0.0
						if maxVal > 0 {
							ratio = v / maxVal
						}
						if ratio < 0.02 && v > 0 {
							ratio = 0.02
						}
						bk := bucket
						idx := i
						bar := ui.Box().Style(s.Of(
							s.Grow(1), s.MinWidth(2), s.Height(s.Percent(float32(ratio*100))), s.Background(snyaPrimary), s.Radius(3),
						))
						bar.Label(shortBucketLabel(bk.Key, ts.Granularity))
						_ = idx
						_ = step
					}
				})
				// Bucket summary list keeps exact values readable without hover.
				if len(ts.Buckets) > 0 {
					wrapRow(func() {
						for _, b := range ts.Buckets {
							bk := b
							iui.Chip(shortBucketLabel(bk.Key, ts.Granularity) + " · " + formatAmount(bk.Amount) + " " + localizeCurrency(bk.Currency))
						}
					})
				}
			})
		})

		// Recent charges.
		sectionHeader(loc("recentCharges"))
		ui.Dynamic(func() {
			if msg := ledger.Err.Get(); msg != "" {
				responseError(msg, func() { ledger.reload() })
				return
			}
			if ledger.Busy.Get() && !ledger.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			entries := ledger.Val.Get()
			if len(entries) == 0 {
				snyaCard(func() { ui.Text(loc("noChargesInWindow")).Style(smallStyle()) })
				return
			}
			snyaCard(func() {
				for _, entry := range entries {
					e := entry
					ui.Column().Style(s.Of(
						s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(12), s.Padding(8, 12), s.Gap(2),
					)).Children(func() {
						ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
							ui.Text(ledgerActionLabel(e.Action)).Style(s.Of(bodyStyle(), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
							ui.Text(formatAmount(e.OriginalAmount) + " " + localizeCurrency(e.Currency)).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold), s.Font(snyaMono)))
						})
						if e.Model != "" && e.Model != e.Action {
							ui.Text(e.Model).Style(s.Of(monoStyle(10.5), s.NoWrap(true), s.MaxLines(1)))
						}
						var where []string
						if e.Surface != "" {
							where = append(where, e.Surface)
						}
						if e.DeviceID != "" {
							where = append(where, e.DeviceID)
						}
						if e.ClientIP != "" {
							where = append(where, e.ClientIP)
						}
						if e.CreatedAt != nil {
							where = append(where, formatLedgerTime(*e.CreatedAt))
						}
						if len(where) > 0 {
							ui.Text(strings.Join(where, " · ")).Style(smallStyle())
						}
					})
				}
			})
		})
	})
}

func shortBucketLabel(key, granularity string) string {
	if granularity == "month" {
		return key
	}
	for _, layout := range []string{time.RFC3339, "2006-01-02T15:04:05", "2006-01-02 15:04:05", "2006-01-02"} {
		if t, err := time.Parse(layout, key); err == nil {
			t = t.Local()
			if granularity == "hour" {
				return t.Format("01-02 15:00")
			}
			return t.Format("01-02")
		}
	}
	return key
}

func formatLedgerTime(t time.Time) string {
	return relativeTime(t)
}
