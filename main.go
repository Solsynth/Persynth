// Snya is a quiet companion that talks through Solar Network and Personality
// Core, built on IUF's native UI and the IslandUI blueprint.
//
//	go run .
//	go run . -server https://api.solian.app
package main

import (
	"flag"
	"log"
	"os"

	"snya/assets"
	"snya/internal/app"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf"
	"src.solsynth.dev/islandui/iuf/ui"
)

//go:generate go run ./tools/build-personad

// Version names the installed build, shown in Settings → General.
const Version = "1.0.0+10"

func main() {
	server := flag.String("server", envOr("SNYA_SERVER", network.DefaultServer), "Solar Network / Personality API base URL")
	flag.Parse()

	assets.RegisterFonts()
	client := network.NewClient(*server)
	application := app.NewApp(client, Version)
	application.EnablePreferencesPersistence(app.DefaultPreferencesPath())
	application.EnableSessionPersistence(app.DefaultSessionPath())
	iuf.App.OnOpenURL(application.HandleOpenURL)

	iuf.App.WhenReady(func() {
		application.ApplyLocale()
		win := iuf.NewWindow(iuf.WindowOptions{
			Title:           "Snya",
			Width:           1060,
			Height:          720,
			MinWidth:        320,
			MinHeight:       500,
			StateKey:        "snya-main",
			TitleBarStyle:   iuf.TitleBarHiddenInset,
			TitleBarHeight:  32,
			BackgroundColor: "light-dark(#f4f6f9, #12151a)",
			Content:         ui.View(application.View),
		})
		application.SetWindow(win)
	})
	if err := iuf.App.Run(); err != nil {
		log.Fatal(err)
	}
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
