// Copyright 2024 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

// Package objectpath_test benchmarks the objectpath package.
//
// These benchmarks measure the performance of encoding and decoding
// object paths, particularly focusing on allocation efficiency.
// Run with: go test -bench=. -benchmem -count=10
package objectpath_test

import (
	"go/types"
	"testing"

	"golang.org/x/tools/go/packages"
	"golang.org/x/tools/go/types/objectpath"
)

// testData holds pre-loaded type information for benchmarks.
// We load a real-world package (grpc-gateway runtime) to get
// realistic type complexity including interfaces, methods, and nested types.
var testData struct {
	pkg     *types.Package
	objects []types.Object
	methods []*types.Func
	fields  []*types.Var
	paths   []objectpath.Path
}

func init() {
	// Load a real package with complex types for realistic benchmarks.
	// grpc-gateway/runtime has interfaces, structs with many fields,
	// and methods - representative of real analyzer workloads.
	cfg := &packages.Config{
		Mode: packages.NeedTypes | packages.NeedTypesInfo | packages.NeedSyntax,
	}
	pkgs, err := packages.Load(cfg, "github.com/grpc-ecosystem/grpc-gateway/v2/runtime")
	if err != nil || len(pkgs) == 0 || pkgs[0].Types == nil {
		// Fallback: load a stdlib package if grpc-gateway not available
		pkgs, err = packages.Load(cfg, "net/http")
		if err != nil || len(pkgs) == 0 {
			panic("failed to load test package: " + err.Error())
		}
	}

	testData.pkg = pkgs[0].Types
	scope := testData.pkg.Scope()

	// Collect diverse objects for comprehensive benchmarking
	for _, name := range scope.Names() {
		obj := scope.Lookup(name)
		testData.objects = append(testData.objects, obj)

		// Collect methods from named types
		if named, ok := obj.Type().(*types.Named); ok {
			for i := 0; i < named.NumMethods(); i++ {
				m := named.Method(i)
				testData.methods = append(testData.methods, m)
				testData.objects = append(testData.objects, m)
			}

			// Collect fields from struct types
			if st, ok := named.Underlying().(*types.Struct); ok {
				for i := 0; i < st.NumFields(); i++ {
					f := st.Field(i)
					testData.fields = append(testData.fields, f)
					testData.objects = append(testData.objects, f)
				}
			}
		}
	}

	// Pre-encode paths for decode benchmarks
	enc := new(objectpath.Encoder)
	for _, obj := range testData.objects {
		if path, err := enc.For(obj); err == nil {
			testData.paths = append(testData.paths, path)
		}
	}
}

// BenchmarkEncoderFor measures the cost of encoding object paths.
// This is a hot path in analyzers that need to serialize object references.
func BenchmarkEncoderFor(b *testing.B) {
	if len(testData.objects) == 0 {
		b.Skip("no test objects available")
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		enc := new(objectpath.Encoder)
		for _, obj := range testData.objects {
			_, _ = enc.For(obj)
		}
	}
}

// BenchmarkEncoderFor_SingleEncoder measures encoding with encoder reuse.
// This pattern is common in analyzers that process many objects.
func BenchmarkEncoderFor_SingleEncoder(b *testing.B) {
	if len(testData.objects) == 0 {
		b.Skip("no test objects available")
	}

	enc := new(objectpath.Encoder)
	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		for _, obj := range testData.objects {
			_, _ = enc.For(obj)
		}
	}
}

// BenchmarkEncoderFor_Methods focuses on method path encoding.
// Methods are common targets for cross-package analysis.
func BenchmarkEncoderFor_Methods(b *testing.B) {
	if len(testData.methods) == 0 {
		b.Skip("no methods available")
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		enc := new(objectpath.Encoder)
		for _, m := range testData.methods {
			_, _ = enc.For(m)
		}
	}
}

// BenchmarkEncoderFor_Fields focuses on struct field path encoding.
func BenchmarkEncoderFor_Fields(b *testing.B) {
	if len(testData.fields) == 0 {
		b.Skip("no fields available")
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		enc := new(objectpath.Encoder)
		for _, f := range testData.fields {
			_, _ = enc.For(f)
		}
	}
}

// BenchmarkObject measures decoding paths back to objects.
func BenchmarkObject(b *testing.B) {
	if len(testData.paths) == 0 {
		b.Skip("no paths available")
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		for _, path := range testData.paths {
			_, _ = objectpath.Object(testData.pkg, path)
		}
	}
}

// BenchmarkRoundTrip measures encode + decode cycles.
// This pattern occurs in analyzers that serialize and deserialize facts.
func BenchmarkRoundTrip(b *testing.B) {
	if len(testData.objects) == 0 {
		b.Skip("no test objects available")
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		enc := new(objectpath.Encoder)
		for _, obj := range testData.objects {
			path, err := enc.For(obj)
			if err != nil {
				continue
			}
			_, _ = objectpath.Object(testData.pkg, path)
		}
	}
}

// BenchmarkEncoderFor_Repeated measures many sequential calls.
// This maximizes the benefit of buffer pooling optimizations.
func BenchmarkEncoderFor_Repeated(b *testing.B) {
	if len(testData.objects) == 0 {
		b.Skip("no test objects available")
	}

	// Use a subset to get more iterations
	objects := testData.objects
	if len(objects) > 100 {
		objects = objects[:100]
	}

	b.ReportAllocs()
	b.ResetTimer()

	for i := 0; i < b.N; i++ {
		enc := new(objectpath.Encoder)
		// Repeat the encoding 10 times to amplify pool reuse benefits
		for j := 0; j < 10; j++ {
			for _, obj := range objects {
				_, _ = enc.For(obj)
			}
		}
	}
}
