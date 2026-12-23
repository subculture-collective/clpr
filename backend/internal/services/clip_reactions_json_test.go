package services

import (
	"encoding/json"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"github.com/stretchr/testify/require"
)

// Clip has its own MarshalJSON, which a type that embeds it inherits. That once
// left the reactions out of every answer.
func TestClipJSONKeepsReactions(t *testing.T) {
	vote := int16(-1)
	clip := models.Clip{Title: "A clip"}
	for name, value := range map[string]any{
		"clips": ClipWithUserData{
			Clip: clip, UserVote: &vote, IsFavorited: true, UpvoteCount: 3, DownvoteCount: 2,
			SubmittedBy: &models.ClipSubmitterInfo{Username: "someone"},
		},
		"feed": ClipWithUserContext{Clip: clip, UserVote: &vote, IsFavorited: true, UpvoteCount: 3, DownvoteCount: 2},
	} {
		t.Run(name, func(t *testing.T) {
			data, err := json.Marshal(value)
			require.NoError(t, err)
			var got struct {
				Title         string
				UserVote      int  `json:"user_vote"`
				IsFavorited   bool `json:"is_favorited"`
				UpvoteCount   int  `json:"upvote_count"`
				DownvoteCount int  `json:"downvote_count"`
			}
			require.NoError(t, json.Unmarshal(data, &got))
			require.Equal(t, "A clip", got.Title)
			require.Equal(t, -1, got.UserVote)
			require.True(t, got.IsFavorited)
			require.Equal(t, 3, got.UpvoteCount)
			require.Equal(t, 2, got.DownvoteCount)
		})
	}
	data, err := json.Marshal(ClipWithUserData{Clip: clip, SubmittedBy: &models.ClipSubmitterInfo{Username: "someone"}})
	require.NoError(t, err)
	require.Contains(t, string(data), `"username":"someone"`)
}
