package services

import (
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
)

func TestUserExportReadme(t *testing.T) {
	id := uuid.New()
	doc := string(userExportReadme(id))
	for _, value := range []string{id.String(), "export_meta.complete", "export_meta.warnings", "privacy@clpr.tv", "support@clpr.tv", "https://clpr.tv/privacy", "https://clpr.tv/terms"} {
		assert.Contains(t, doc, value)
	}
	assert.NotContains(t, doc, "clpr.gg")
	assert.NotContains(t, doc, "all your personal data")
}
