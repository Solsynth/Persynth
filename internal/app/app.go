// Package app is the composition root for Snya's native UI.
package app

import (
	"snya/internal/app/ui"
	"snya/internal/network"
)

// App is the window's model, as built by the UI package.
type App = ui.App

// NewApp wires the UI to the Solar Network client in main.
func NewApp(client *network.Client, version string) *App {
	auth := network.NewAuthService(client.Server)
	return ui.NewApp(ui.Options{Version: version, Server: client.Server, Client: client, Auth: auth})
}

// DefaultPreferencesPath returns the per-user path used to persist preferences.
func DefaultPreferencesPath() string { return ui.DefaultPreferencesPath() }

// DefaultSessionPath returns the per-user path used to persist the session.
func DefaultSessionPath() string { return ui.DefaultSessionPath() }
