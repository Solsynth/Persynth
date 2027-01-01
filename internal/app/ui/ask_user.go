package ui

import (
	"strings"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// askUserForm renders an ask_user request: structured choices, multi-select
// options and optional free text, then hands the normalized answers on.
func askUserForm(c *ui.Context, questions []network.AskUserQuestion, onSubmit func([]network.AskUserAnswer) error) ui.Element {
	selected := map[string]*ui.Signal[[]string]{}
	texts := map[string]*ui.Signal[string]{}
	for _, q := range questions {
		sel := []string{}
		if q.DefaultValue != "" {
			sel = []string{q.DefaultValue}
		}
		selected[q.ID] = ui.NewSignalFunc(sel, nil)
		texts[q.ID] = ui.NewSignal(q.DefaultValue)
	}
	errSig := ui.NewSignal("")
	submitting := ui.NewSignal(false)

	col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(12), s.Padding(20, 20, 20, 20)))
	col.Children(func() {
		for _, q := range questions {
			question := q
			ui.Column().Style(s.Of(
				s.Width(s.Fill), s.Background(snyaSurfaceLow), s.Radius(16), s.Padding(16), s.Gap(8),
			)).Children(func() {
				if question.Header != "" {
					ui.Text(question.Header).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
				}
				title := question.Question
				if title == "" {
					title = question.ID
				}
				ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				if len(question.Options) > 0 {
					wrapRow(func() {
						for _, opt := range question.Options {
							option := opt
							sel := selected[question.ID]
							filterChip(option.Label, func() bool {
								return containsString(sel.Get(), option.Label)
							}, func() {
								if submitting.Peek() {
									return
								}
								errSig.Set("")
								cur := sel.Peek()
								if question.MultiSelect {
									if containsString(cur, option.Label) {
										sel.Set(removeString(cur, option.Label))
									} else {
										sel.Set(append(append([]string{}, cur...), option.Label))
									}
								} else {
									if containsString(cur, option.Label) && len(cur) == 1 {
										sel.Set(nil)
									} else {
										sel.Set([]string{option.Label})
									}
								}
							})
						}
					})
				}
				if question.AllowFreeText {
					placeholder := loc("typeAnswer")
					if len(question.Options) > 0 {
						placeholder = loc("additionalComments")
					}
					iui.TextField(texts[question.ID], iui.FieldOptions{Placeholder: placeholder})
				}
			})
		}
		ui.Dynamic(func() {
			if msg := errSig.Get(); msg != "" {
				errorNote(msg)
			}
		})
		ui.Dynamic(func() {
			iui.ButtonPrimary(loc("sendAnswer"), iui.ButtonOptions{
				Disabled: submitting.Get(),
				OnClick: func() {
					if submitting.Peek() {
						return
					}
					var answers []network.AskUserAnswer
					for _, q := range questions {
						sel := selected[q.ID].Peek()
						text := strings.TrimSpace(texts[q.ID].Peek())
						if len(sel) == 0 && text == "" {
							errSig.Set(loc("answerAllQuestions"))
							return
						}
						answers = append(answers, network.AskUserAnswer{ID: q.ID, Selected: sel, Text: text})
					}
					submitting.Set(true)
					errSig.Set("")
					go func() {
						err := onSubmit(answers)
						if c != nil {
							c.Post(func() {
								submitting.Set(false)
								if err != nil {
									errSig.Set(network.ErrorMessage(err))
								}
							})
						}
					}()
				},
			})
			_ = icons.MaterialSend
		})
	})
	return col
}

func containsString(list []string, want string) bool {
	for _, s := range list {
		if s == want {
			return true
		}
	}
	return false
}

func removeString(list []string, want string) []string {
	out := make([]string, 0, len(list))
	for _, s := range list {
		if s != want {
			out = append(out, s)
		}
	}
	return out
}
