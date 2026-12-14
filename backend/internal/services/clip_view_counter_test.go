package services

import (
	"reflect"
	"testing"
)

func TestCrossedViewMilestones(t *testing.T) {
	cases := []struct {
		before, after int64
		want          []int64
	}{
		{98, 99, nil},
		{99, 100, []int64{100}},
		{100, 101, nil},
		{98, 600, []int64{100, 500}},
		{0, 0, nil},
	}
	for _, c := range cases {
		if got := crossedViewMilestones(c.before, c.after); !reflect.DeepEqual(got, c.want) {
			t.Errorf("crossedViewMilestones(%d, %d) = %v, want %v", c.before, c.after, got, c.want)
		}
	}
}
