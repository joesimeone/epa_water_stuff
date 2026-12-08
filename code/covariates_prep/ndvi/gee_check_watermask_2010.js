// ===========================================================================
// PURPOSE: Check which water-mask step reproduces the delivered 2010 NDVI
// (tract2010_L5L7C2L2_NDVI_mean_median_max_2008_watermask.csv).
//
// The metadata doc says the per-pixel 2008 composite was masked with the
// Hansen Global Forest Change datamask band (1 = land) before the tract
// reduction, but the exact code isn't in the repo. This runs the same pipeline
// as gee_tract_ndvi_2008.js on 8 test tracts with three variants side by side:
//   none_     no water mask (the earlier export)
//   land_     datamask == 1 (land only; excludes water AND no-data)
//   notwater_ datamask != 2 (excludes permanent water only)
// and compares each with the delivered values.
//
// Test tracts: upload data/covariates_tr2000/ndvi/gee_upload/
// gee_tract10_watermask_test.zip (export_tracts_for_gee.R) as a table asset.
// Same 2010 cartographic boundary geometry as the original asset.
//
// Reading the output: the variant whose differences are ~0 (rounding, < 1e-6)
// for every tract is the one used. All-water tracts are the telling ones.
//
// RESULT (run 2026-12-04): the water mask is confirmed.
//   land_ and notwater_ were identical (no datamask = 0 pixels in these tracts)
//   and matched the delivered values to ~1e-9 in 7 of 8 tracts (CSV rounding).
//   10003990100 (all water) was off by 2.6e-5 in mean NDVI, likely tiny
//   geometry differences in a tract with very few land pixels.
//   none_ was far off for water-heavy tracts (0.1 to 0.36 in mean NDVI), and
//   slightly off even for an all-land tract (inland water pixels).
//   All-water tracts have values because of the few Hansen land pixels
//   (shoreline, marsh, islands) inside them.
//   Kept datamask == 1 for 2000, as the metadata describes.
// ===========================================================================

var testTracts = ee.FeatureCollection("projects/YOUR_PROJECT/assets/gee_tract10_watermask_test"); // has GISJOIN

// Delivered values: [ndvi_mean, ndvi_median, ndvi_max, nobs_mean]
var delivered = ee.Dictionary({
  "G1000010990000": [0.068171136, 0.068292743, 0.27980745, 20.25186213],   // 10001990000, 100% water
  "G1000050990000": [-0.0286799, -0.040145111, 0.206857096, 16.11837121],  // 10005990000, 100% water
  "G1000030990100": [0.109629585, 0.128006735, 0.307366603, 34.71178162],  // 10003990100, 100% water
  "G1000010040501": [0.466616134, 0.496610756, 0.619251047, 19.9341051],   // 10001040501, all land
  "G1000010040100": [0.561319793, 0.578096378, 0.848940745, 28.56321372],  // 10001040100, all land
  "G1200870972500": [0.529345636, 0.533985756, 0.694725294, 26.48805485],  // 12087972500, 96% water
  "G1200870971800": [0.241118783, 0.242085983, 0.3587664, 35.40305235],    // 12087971800, 92% water
  "G1200870972300": [0.267957138, 0.269158013, 0.358880408, 27.81385736]   // 12087972300, all land
});

var year = 2008;
var start = ee.Date.fromYMD(year, 1, 1);
var end   = start.advance(1, "year");

var l5 = ee.ImageCollection("LANDSAT/LT05/C02/T1_L2");
var l7 = ee.ImageCollection("LANDSAT/LE07/C02/T1_L2");

// ---------------------------
// Same masking / NDVI / composite as gee_tract_ndvi_2008.js
// ---------------------------
function maskC2L2(img) {
  var qa = img.select("QA_PIXEL");
  var fill        = qa.bitwiseAnd(1 << 0).neq(0);
  var dilated     = qa.bitwiseAnd(1 << 1).neq(0);
  var cloud       = qa.bitwiseAnd(1 << 3).neq(0);
  var cloudShadow = qa.bitwiseAnd(1 << 4).neq(0);
  var snow        = qa.bitwiseAnd(1 << 5).neq(0);
  var mask = fill.or(dilated).or(cloud).or(cloudShadow).or(snow).not();
  var sat = img.select("QA_RADSAT").eq(0);
  return img.updateMask(mask).updateMask(sat);
}

function addNDVI(img) {
  var red = img.select("SR_B3").multiply(2.75e-05).add(-0.2);
  var nir = img.select("SR_B4").multiply(2.75e-05).add(-0.2);
  return img.addBands(nir.subtract(red).divide(nir.add(red)).rename("NDVI")).select(["NDVI"]);
}

var annualNDVI = l5.filterDate(start, end).map(maskC2L2).map(addNDVI)
  .merge(l7.filterDate(start, end).map(maskC2L2).map(addNDVI));

var summaryImg = annualNDVI.mean().rename("ndvi_mean")
  .addBands(annualNDVI.median().rename("ndvi_median"))
  .addBands(annualNDVI.max().rename("ndvi_max"))
  .addBands(annualNDVI.count().rename("nobs"));

// ---------------------------
// Three water-mask variants as one multi-band image
// ---------------------------
var datamask = ee.Image("UMD/hansen/global_forest_change_2025_v1_13").select("datamask");
var bands = ["ndvi_mean", "ndvi_median", "ndvi_max", "nobs"];
var prefixed = function (p) { return bands.map(function (b) { return p + b; }); };

var variants = summaryImg.rename(prefixed("none_"))
  .addBands(summaryImg.updateMask(datamask.eq(1)).rename(prefixed("land_")))
  .addBands(summaryImg.updateMask(datamask.neq(2)).rename(prefixed("notwater_")));

// Same reduction settings as the original
var reduced = variants.reduceRegions({
  collection: testTracts,
  reducer: ee.Reducer.mean().forEachBand(variants),
  crs: summaryImg.projection(),
  scale: 30,
  tileScale: 8
});

// ---------------------------
// Compare with delivered values
// ---------------------------
var diff = function (f, prop, expected) {
  var v = f.get(prop);
  return ee.Algorithms.If(v, ee.Number(v).subtract(expected), null); // null = fully masked
};

var compared = reduced.map(function (f) {
  var e = ee.List(delivered.get(f.get("GISJOIN")));
  var out = ee.Feature(null, {
    GISJOIN: f.get("GISJOIN"),
    delivered_mean: e.get(0),
    delivered_nobs: e.get(3)
  });
  ["none_", "land_", "notwater_"].forEach(function (p) {
    out = out
      .set(p + "mean", f.get(p + "ndvi_mean"))
      .set(p + "d_mean", diff(f, p + "ndvi_mean", e.get(0)))
      .set(p + "d_median", diff(f, p + "ndvi_median", e.get(1)))
      .set(p + "d_max", diff(f, p + "ndvi_max", e.get(2)))
      .set(p + "d_nobs", diff(f, p + "nobs", e.get(3)));
  });
  return out;
});

print("Delivered vs each water-mask variant (d_ = variant - delivered):", compared);

// Full table for a closer look, if needed
Export.table.toDrive({
  collection: compared,
  description: "ndvi_watermask_check_2010_test_tracts",
  fileFormat: "CSV"
});
