package ui

import (
	"snya/locales"

	"src.solsynth.dev/islandui/iuf/i18n"
)

// loc says one message of the app's catalog in the language it shows.
func loc(key string) string { return locales.Catalog.Say(key, nil) }

// locf says one message with its arguments.
func locf(key string, args map[string]any) string { return locales.Catalog.Say(key, args) }

// funcLoc is the string-returning form used by helpers that take a static key.
func funcLoc(key string) string { return loc(key) }

// currentLocale is the language the app is showing.
func currentLocale() string { return i18n.Locale() }
