# OpenSEO

[OpenSEO](https://github.com/every-app/open-seo) is an open source SEO platform: site audits, rank tracking, keyword research, Search Console and Analytics reports, and an MCP server for AI assistants. This chart runs its official standalone edition, the same one as the [Docker setup](https://github.com/every-app/open-seo/blob/main/docs/SELF_HOSTING_DOCKER.md), on Kubernetes.

This is a community chart. It is not made or supported by the OpenSEO authors.

## What it runs

- **App pod**, a single replica with five containers from two official images:
  - `web`: nginx, the only entry point.
  - `runtime`: [celld](https://github.com/denoland/celld), which runs the OpenSEO code.
  - `crawl-gateway`: the proxy of the site audits, which refuses private and internal addresses.
  - `prepare` and `init`: at each start, they write the configuration, load the app into the runtime and run the database migrations.
- **Storage pod**, [RustFS](https://github.com/rustfs/rustfs) on a persistent volume. It keeps everything: accounts, projects, reports and the loaded code. You can use an external S3 bucket in its place.

The two pods typically use 1 to 2 GiB of memory together.

## Requirements

- Kubernetes 1.29 or later, for native sidecar containers. With Argo CD, version 2.12 or later.
- Block storage for the volume. If the cluster has no default StorageClass, set `rustfs.persistence.storageClass` in the first install: it cannot be added later. RustFS does not support NFS and similar, such as Amazon EFS.
- Nodes with 4 KiB memory pages, amd64 or arm64, in a cluster whose main IP family is IPv4.
- A domain or subdomain of its own. OpenSEO cannot be served under a path.
- Outbound HTTPS to the sites you audit, to the providers you use, and to cloudflare-dns.com, which OpenSEO asks for the address of each audited site.

## Installing

1. Create the credentials. Keep a copy somewhere safe: a backup of the data is only complete with them.

   ```bash
   kubectl create namespace open-seo
   kubectl -n open-seo create secret generic open-seo-credentials \
     --from-literal=BETTER_AUTH_SECRET="$(openssl rand -hex 32)" \
     --from-literal=AWS_ACCESS_KEY_ID=openseo \
     --from-literal=AWS_SECRET_ACCESS_KEY="$(openssl rand -hex 32)"
   ```

2. Install, still without exposing it. `config.baseUrl` is the address people will use.

   ```bash
   helm repo add cloudscript https://charts.cloudscript.com.br
   helm install open-seo cloudscript/open-seo \
     --namespace open-seo \
     --set credentials.existingSecret=open-seo-credentials \
     --set config.baseUrl=https://seo.example.com \
     --wait --timeout 10m
   ```

3. Create the administrator **before** exposing OpenSEO: while there is no account, the first visitor can create it.

   ```bash
   read -rs PASSWORD && printf '%s' "$PASSWORD" | kubectl -n open-seo exec -i deploy/open-seo -c runtime -- \
     node /opt/standalone/admin.mjs create-user you@example.com "Your Name"
   ```

   The command waits for you to type the password, without showing it, and press Enter. It must have 8 to 128 characters. Invite everyone else from the app. For a lost password, use `reset-password you@example.com` in the same way.

4. Expose it, as in the next section.

To try it without a domain, leave `config.baseUrl` empty and open http://localhost:3001 with:

```bash
kubectl -n open-seo port-forward svc/open-seo 3001:80
```

Use exactly this port and address. Sign-in works only through the configured URL.

## Exposing

With an ingress controller:

```yaml
ingress:
  enabled: true
  className: nginx
  hostname: seo.example.com
  tls:
    - hosts: [seo.example.com]
      secretName: open-seo-tls
```

With the Gateway API:

```yaml
httpRoute:
  enabled: true
  parentRefs:
    - name: my-gateway
      namespace: my-gateway-namespace
  hostnames: [seo.example.com]
  timeouts:
    request: 3600s
```

In both cases:

- Serve it over HTTPS. OpenSEO accepts plain HTTP only on localhost.
- The AI chat streams each answer in one HTTP response, and some take minutes. Let the proxy wait for up to 3600 seconds, turn response buffering off and accept bodies of 20 MB. These are the values OpenSEO uses in its own nginx.
- Set `web.trustedProxies` to the addresses of the proxy. Otherwise, all the visitors look like one, and share the same limit of sign-in attempts.

## Google and other providers

OpenSEO starts without any provider key. Site audits, Search Console, Analytics and the MCP server work without paid data. Keywords, rankings and backlinks need one of the data providers.

Add the keys you want to the credentials Secret, by variable name, then restart the app with `kubectl -n open-seo rollout restart deploy/open-seo`:

| Key | Used for |
| --- | --- |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | Search Console and Analytics, with your own Google OAuth app |
| `DATAFORSEO_API_KEY` | Keywords, rankings, backlinks, and Lighthouse in the site audits |
| `TREG_API_TOKEN` | The same data as DataForSEO, bought per call |
| `CLORO_API_KEY` | Search results and AI visibility. Also set `SERP_PROVIDER` or `AI_VISIBILITY_PROVIDER` to `cloro` in `config.env` |
| `CONTEXT_API_KEY` | JavaScript rendering in the site audits, and the web research tools of the MCP server |
| `OPENROUTER_API_KEY` | AI chat, website research and AI prompt suggestions |
| `GOOGLE_MAPS_API_KEY` | Map of the local rankings |
| `CRAWLER_ACCESS_SECRET` | Encrypts the Shopify crawler signatures you save. At least 32 characters |

For Google, register two redirect addresses in the OAuth app: `<config.baseUrl>/api/gsc/oauth/callback` and `<config.baseUrl>/api/ga4/oauth/callback`. The OpenSEO documentation explains each provider: [Search Console](https://github.com/every-app/open-seo/blob/main/docs/SELF_HOSTING_GOOGLE_SEARCH_CONSOLE.md), [Analytics](https://github.com/every-app/open-seo/blob/main/docs/SELF_HOSTING_GOOGLE_ANALYTICS.md) and [DataForSEO](https://github.com/every-app/open-seo/blob/main/docs/DATAFORSEO_API_KEY.md).

## External object storage

```yaml
rustfs:
  enabled: false
objectStorage:
  endpointUrl: https://s3.us-east-1.amazonaws.com
  region: us-east-1
  bucket: my-open-seo-bucket
```

- Create the bucket first, private and only for this installation. The chart does not create it.
- The store must support conditional writes. Amazon S3, Cloudflare R2 and Tigris do; Backblaze B2, Hetzner and DigitalOcean Spaces do not.
- OpenSEO needs a static access key. It must be able to list the bucket, and to read, write and delete its objects. IAM roles for service accounts do not work yet: the scripts in the OpenSEO image sign with the key.
- Leave object versioning off, or expire the old versions. OpenSEO rewrites small objects all the time.

## Backup and restore

The backup is the storage volume plus the credentials Secret. Keep both private: the volume contains the data and all the keys in clear text. If you lose the Secret, the volume still opens with new credentials, but everyone has to sign in again, and the Google connections and analytics keys saved in OpenSEO have to be set up again.

1. Stop the app: `helm upgrade ... --set replicaCount=0`, or the same change in Git.
2. Take a snapshot of the volume. In the installation above, its claim is `data-open-seo-storage-0`.
3. Start the app again with `replicaCount=1`.

To restore:

1. Create a claim from the snapshot.
2. Install with the same credentials, with `rustfs.persistence.existingClaim` set to the name of that claim, and without exposing it yet. In a release that already exists, stop the app and delete the StatefulSet `open-seo-storage` first: Kubernetes does not accept this change in place. The old claim stays. With Argo CD, change Git before you delete it, or it may come back as it was.
3. Check that the accounts are there:

   ```bash
   kubectl -n open-seo exec deploy/open-seo -c runtime -- curl -s http://127.0.0.1/api/sign-up-status
   ```

   The answer must have `"firstAccount":false`. With `true`, the volume is empty, and the first visitor would become the administrator.
4. Expose it.

Test the restore before you need it.

## Upgrading

Make a backup first. `helm rollback` brings the old version back, but not the old data: database migrations are not undone.

OpenSEO is offline during an upgrade, and each time its pod moves to another node. Expect about 30 seconds plus the image download.

Kubernetes does not accept changes to `rustfs.persistence` after the installation: the upgrade fails. To grow the volume, change the claim itself, and leave `size` as it is. Its storage class must allow expansion.

```bash
kubectl -n open-seo edit pvc data-open-seo-storage-0
```

## Uninstalling

`helm uninstall` keeps the storage volume. To delete the data for good, also delete that claim, `data-open-seo-storage-0` in the installation above, and the credentials Secret.

## Security notes

- The pods run without root, without Linux capabilities, with a read-only root filesystem and without a service account token. They fit the `restricted` Pod Security Standard.
- The bucket contains all the credentials in clear text, because OpenSEO keeps them with the loaded code. Old values stay there after you change them, so also revoke a leaked key at its provider.
- The network policies matter: inside the pod, the runtime and the crawl gateway accept connections without the rules of nginx. They need a network plugin that enforces them. On Amazon EKS, this is an option of the VPC CNI, off by default.
- With `config.authMode=local_noauth`, whoever reaches OpenSEO is its administrator. The chart refuses to expose it like this, unless you set `config.allowPublicNoAuth`.

## Troubleshooting

`kubectl -n open-seo get pods` shows `Init:N/4` while the app starts. If it stays there, look at the logs of each step:

```bash
kubectl -n open-seo logs deploy/open-seo -c prepare
kubectl -n open-seo logs deploy/open-seo -c init
kubectl -n open-seo logs deploy/open-seo -c runtime
kubectl -n open-seo logs statefulset/open-seo-storage
```

- `Waiting for the object storage` in `runtime`: the storage pod is not ready, or the external endpoint cannot be reached.
- `NoSuchBucket` in `runtime`: the external bucket does not exist.
- `409 Conflict` in `init`, right after a restart: normal. The previous runtime still holds the data for a few seconds, and `init` tries again.
- A site audit that does not start: `runtime` may be short of memory. Near its limit it takes no new work, and the log does not always say so (`shedding on the absolute memory cap`). Increase `runtime.resources.limits.memory` and, in the same proportion, `CELLD_MAX_RSS_MB` in `runtime.env` (a string: use quotes, or `--set-string`).
- `/api/health` answers `200` even with a problem. The `status` field in the body tells if everything is fine.

## Values

The comments in [values.yaml](./values.yaml) have the details and examples.

### General

| Parameter | Description | Default |
| --- | --- | --- |
| `replicaCount` | 1 runs OpenSEO, 0 stops it. The standalone edition does not support more | `1` |
| `image.repository` | Image repository | `ghcr.io/every-app/open-seo-standalone` |
| `image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `image.tag` | Image tag. Empty uses the chart appVersion | `""` |
| `image.digest` | Optional digest. It wins over the tag | `""` |
| `imagePullSecrets` | Image pull secrets for all the pods | `[]` |
| `nameOverride` | Override the name of the chart | `""` |
| `fullnameOverride` | Override the full name of the chart | `""` |

### OpenSEO

| Parameter | Description | Default |
| --- | --- | --- |
| `config.baseUrl` | Public URL, an https origin without a path. Empty derives it from the ingress or the httpRoute | `""` |
| `config.authMode` | password: accounts. local_noauth: every visitor is the administrator | `password` |
| `config.allowPublicNoAuth` | Accept local_noauth together with the ingress, the httpRoute or a Service that is not ClusterIP | `false` |
| `config.env` | Other settings that are not secret, by variable name | `{}` |
| `credentials.existingSecret` | Name of a Secret with BETTER_AUTH_SECRET, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY and optional provider keys | `""` |
| `credentials.betterAuthSecret` | Signs the sessions, at least 32 characters. Used without existingSecret | `""` |
| `credentials.accessKeyId` | Object storage user, at least 3 characters, without colon, equals sign, comma or space. Used without existingSecret | `openseo` |
| `credentials.secretAccessKey` | Object storage password, at least 8 characters. Used without existingSecret | `""` |
| `credentials.providerKeys` | Provider keys, by variable name. Used without existingSecret | `{}` |
| `objectStorage.bucket` | Bucket used only by this installation | `openseo` |
| `objectStorage.region` | Storage region | `us-east-1` |
| `objectStorage.endpointUrl` | Endpoint of an external S3-compatible store | `""` |

### Exposure

| Parameter | Description | Default |
| --- | --- | --- |
| `service.type` | Type of service | `ClusterIP` |
| `service.port` | Port for the service | `80` |
| `service.annotations` | Annotations for the service | `{}` |
| `ingress.enabled` | Enable ingress | `false` |
| `ingress.className` | Ingress class name | `""` |
| `ingress.annotations` | Annotations for the ingress | `{}` |
| `ingress.hostname` | Hostname for the ingress | `""` |
| `ingress.tls` | TLS configuration | `[]` |
| `httpRoute.enabled` | Enable HTTPRoute | `false` |
| `httpRoute.annotations` | Annotations for the HTTPRoute | `{}` |
| `httpRoute.parentRefs` | Gateways to attach to | `[]` |
| `httpRoute.hostnames` | Hostnames matched by the route | `[]` |
| `httpRoute.timeouts` | Timeouts of the route, if the Gateway supports them | `{}` |
| `networkPolicy.enabled` | Create the network policies | `true` |
| `networkPolicy.webFrom` | Who can reach the web port. Empty allows any | `[]` |
| `networkPolicy.storageFrom` | Who else can reach the storage | `[]` |

### App pod

| Parameter | Description | Default |
| --- | --- | --- |
| `runtime.env` | Settings of celld, by variable name | see values.yaml |
| `runtime.startupProbe` | Startup probe | see values.yaml |
| `runtime.livenessProbe` | Liveness probe | see values.yaml |
| `runtime.resources` | Resource requests and limits | see values.yaml |
| `init.resources` | Resource requests and limits | see values.yaml |
| `crawlGateway.startupProbe` | Startup probe | see values.yaml |
| `crawlGateway.resources` | Resource requests and limits | see values.yaml |
| `web.image.repository` | Image repository | `docker.io/library/nginx` |
| `web.image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `web.image.tag` | Image tag | `1.30.7-alpine` |
| `web.image.digest` | Optional digest. It wins over the tag | `""` |
| `web.trustedProxies` | Address ranges of the proxies in front of OpenSEO | `[]` |
| `web.realIpHeader` | Header with the visitor address | `X-Forwarded-For` |
| `web.livenessProbe` | Liveness probe | see values.yaml |
| `web.readinessProbe` | Readiness probe | see values.yaml |
| `web.securityContext` | Merged over securityContext | see values.yaml |
| `web.resources` | Resource requests and limits | see values.yaml |
| `serviceAccount.create` | Create a service account | `true` |
| `serviceAccount.annotations` | Annotations for the service account | `{}` |
| `serviceAccount.name` | Name of the service account. Empty uses the fullname | `""` |
| `podAnnotations` | Annotations for the app pod | `{}` |
| `podLabels` | Labels for the app pod | `{}` |
| `podSecurityContext` | Security context for the app pod | see values.yaml |
| `securityContext` | Security context for all the containers | see values.yaml |
| `terminationGracePeriodSeconds` | Time to stop the app pod | `75` |
| `dnsConfig` | DNS options for the app pod | see values.yaml |
| `priorityClassName` | Priority class for the app pod | `""` |
| `nodeSelector` | Node selector for the app pod | `{}` |
| `tolerations` | Tolerations for the app pod | `[]` |
| `affinity` | Affinity rules for the app pod | `{}` |

### Bundled storage

| Parameter | Description | Default |
| --- | --- | --- |
| `rustfs.enabled` | Run RustFS. Set to false to use objectStorage.endpointUrl | `true` |
| `rustfs.image.repository` | Image repository | `docker.io/rustfs/rustfs` |
| `rustfs.image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `rustfs.image.tag` | Image tag | `1.0.3` |
| `rustfs.image.digest` | Optional digest. It wins over the tag | `""` |
| `rustfs.env` | Settings of RustFS, by variable name | see values.yaml |
| `rustfs.persistence.existingClaim` | Use an existing PersistentVolumeClaim, such as one restored from a backup | `""` |
| `rustfs.persistence.size` | Size of the volume | `10Gi` |
| `rustfs.persistence.storageClass` | Storage class. Empty uses the default of the cluster | `""` |
| `rustfs.persistence.accessModes` | Access modes of the volume | `["ReadWriteOnce"]` |
| `rustfs.persistence.annotations` | Annotations for the claim | `{}` |
| `rustfs.startupProbe` | Startup probe | see values.yaml |
| `rustfs.livenessProbe` | Liveness probe | see values.yaml |
| `rustfs.readinessProbe` | Readiness probe | see values.yaml |
| `rustfs.resources` | Resource requests and limits | see values.yaml |
| `rustfs.podAnnotations` | Annotations for the storage pod | `{}` |
| `rustfs.podLabels` | Labels for the storage pod | `{}` |
| `rustfs.podSecurityContext` | Security context for the storage pod | see values.yaml |
| `rustfs.terminationGracePeriodSeconds` | Time to stop the storage pod | `60` |
| `rustfs.priorityClassName` | Priority class for the storage pod | `""` |
| `rustfs.nodeSelector` | Node selector for the storage pod | `{}` |
| `rustfs.tolerations` | Tolerations for the storage pod | `[]` |
| `rustfs.affinity` | Affinity rules for the storage pod | `{}` |

## License

This chart is licensed under Apache-2.0. OpenSEO is licensed under MIT, and celld and RustFS under Apache-2.0.
