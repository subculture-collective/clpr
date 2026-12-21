package main

import (
	"context"
	"errors"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	"github.com/stretchr/testify/assert"
)

func TestConnectOpenSearchKeepsClientWhenServerIsNotUpYet(t *testing.T) {
	cfg := &config.Config{}
	cfg.OpenSearch.URL = "http://127.0.0.1:1"
	assert.NotNil(t, connectOpenSearch(cfg))

	cfg.OpenSearch.URL = ""
	assert.Nil(t, connectOpenSearch(cfg))
}

func TestInitializeSearchIndicesRetriesUntilItWorks(t *testing.T) {
	calls := 0
	initializeSearchIndices(func(context.Context) error {
		calls++
		if calls < 3 {
			return errors.New("connection refused")
		}
		return nil
	}, time.Millisecond)
	assert.Equal(t, 3, calls)
}
