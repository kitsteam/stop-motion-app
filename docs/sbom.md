# Image SBOM

Every release attaches a CycloneDX SBOM per platform image, such as
`stop-motion-app-linux-amd64.cdx.json`, and signs it as an attestation on that
image's digest. `.github/workflows/sbom.yml` generates and signs the SBOMs.
`.github/sbom.json` sets the supplier, the license and the packages each SBOM
must list. The release run fails when one of them is missing.

The app runs as a bundle, so the image build writes the app and each of its
runtime dependencies to the CycloneDX file
`/usr/share/stopclip/stop-motion-app.cdx.json` with `pnpm sbom`. The SBOM lists
those packages from there. `.github/scripts/sbom/strip-emails.jq` removes the
email addresses that pnpm copies from each package author, and the image build
fails if one remains.

The release workflow applies the filters in `.github/scripts/sbom/`
(`set-root-component.jq` and `strip-emails.jq`) to the SBOM that Syft writes.
They are identical in every repository. A package without a version keeps the
version `UNKNOWN`. Syft reports one for an import path that holds its own
`package.json` inside an npm package, such as `rxjs/operators`, next to the
package itself.

A release on a fork publishes the image without an SBOM and shows a warning,
because the fork's `.github/sbom.json` still names the image and supplier of
this repository. To turn the SBOM on, set `images[].image` to the fork's image
and `supplier` to the fork's supplier name and URL.

Images carry the plain version as tag, such as `1.2.3`. List the platform
digests of a release, then verify one:

```bash
docker buildx imagetools inspect ghcr.io/kitsteam/stop-motion-app:<version>
gh attestation verify oci://ghcr.io/kitsteam/stop-motion-app@sha256:<platform digest> \
  --repo kitsteam/stop-motion-app \
  --predicate-type https://cyclonedx.org/bom \
  --signer-workflow kitsteam/stop-motion-app/.github/workflows/sbom.yml \
  --source-ref refs/tags/<version>
```

Scan an SBOM with Grype:

```bash
gh release download <version> --repo kitsteam/stop-motion-app --pattern '*.cdx.json'
grype sbom:stop-motion-app-linux-amd64.cdx.json
```
