# 운영 설정값·비밀값 목록 (SSM Parameter Store)

서비스 서버의 `stockdrop-deploy`가 이 경로를 읽어 컨테이너 환경변수와 파일을 만듭니다.
각 서비스의 `application.yaml`, `application-prod.yaml`에서 기본값이 없는 값과, 현재 서버에서 켜 둔 기능 플래그를 기준으로 정리했습니다.

## 입력 스크립트

`scripts/put-parameters.ps1`이 아래 값을 모두 넣습니다. 여러 번 실행해도 되고, 이미 있는 비밀값은 덮어쓰지 않습니다.

```powershell
.\scripts\put-parameters.ps1 -DryRun                             # 넣을 이름만 확인
.\scripts\put-parameters.ps1                                     # apply 전: DB 공통 비밀번호·외부 키 입력
cd envs\prod; terraform output -json > ..\..\tf-output.json; cd ..\..
.\scripts\put-parameters.ps1 -TerraformOutput .\tf-output.json   # apply 뒤: RDS·Redis 주소
Remove-Item .\tf-output.json
```

- 기존 서버 데이터를 옮길 때는 `-EnvRoot <서비스 폴더들이 있는 경로>`를 줍니다. JWT 서명 키·판매자 암호화 키·푸시 암호화 키·VAPID 키·서비스 인증 비밀값을 그 서버의 `.env`, `.keys`에서 그대로 가져옵니다. 다르면 기존 데이터를 복호화하지 못합니다.
- 새로 만드는 값에는 Node.js(키 생성)와 Docker(BCrypt 해시)가 필요합니다.
- 값은 컨테이너 env 파일에 작은따옴표로 감싸 들어갑니다. Compose가 `$`를 변수로 해석해 BCrypt 해시가 깨지는 것을 막기 위해서입니다. 값에 작은따옴표를 넣지 않습니다.

## 규칙

| 경로 | 용도 |
|---|---|
| `/stockdrop/prod/shared/<이름>` | 모든 서비스에 들어가는 공통 값 |
| `/stockdrop/prod/<서비스>/<이름>` | 서비스별 값. shared와 이름이 같으면 이 값이 우선합니다. |
| `/stockdrop/prod/<서비스>/files/<파일명>` | base64로 저장한 파일. 컨테이너의 `/run/secrets/stockdrop/<파일명>`에 읽기 전용으로 붙습니다. |
| `/stockdrop/prod/release/<서비스>` | 배포할 이미지 태그. CD가 갱신합니다. |

- **S** 표시는 `SecureString`, 나머지는 `String`으로 저장합니다.
- 값은 한 줄이어야 합니다. 4KB를 넘으면 Advanced 등급(유료)이 필요합니다.
- 아래 값은 부팅 스크립트가 자동으로 넣으므로 저장하지 않습니다: `SPRING_PROFILES_ACTIVE`, `SERVICE_HOSTNAME`, `SERVICE_PORT`, `SERVER_PORT`, `SERVICE_INSTANCE_ID`, `EUREKA_CLIENT_ENABLED`, `EUREKA_DEFAULT_ZONE`, `KAFKA_BOOTSTRAP_SERVERS`, Eureka의 `EUREKA_HOSTNAME`·`EUREKA_INSTANCE_ID`·`EUREKA_PEER_URL`.
- 도메인은 `stockdrop.cloud`입니다. `<RDS>`는 `terraform output rds`의 endpoint, `<버킷:이름>`은 `terraform output s3_buckets`의 값입니다. Command DB는 내부 DNS `command-db.stockdrop.internal`입니다.

## shared

| 이름 | 예 / 설명 |
|---|---|
| `JWT_ISSUER` | `https://api.stockdrop.cloud`. Account가 발급하고 모든 서비스가 같은 값으로 검증합니다. |
| `JWT_AUDIENCE` | `stockdrop-api` |
| `ACCOUNT_JWKS_URI` | `https://api.stockdrop.cloud/.well-known/jwks.json`. Gateway가 Account로 전달하는 고정 주소입니다. |
| `APP_ALLOWED_ORIGINS` | `https://stockdrop-app.vercel.app,https://stockdrop.cloud`. 쉼표를 포함한 한 문자열로 저장하며 Account, Gateway, PurchaseGateway가 목록으로 읽습니다. |
| `MONITORING_SCRAPE_TOKEN` **S** | 32자 이상 임의 문자열. 모니터링 EC2의 `secrets/scrape-token`과 같은 값입니다. |
| `MONITORING_OUTBOX_ENABLED` | `true` (Outbox가 없는 서비스는 무시합니다) |
| `ORDER_SERVICE_SUBJECT` | Order가 다른 서비스를 호출할 때의 주체 이름. Account, ProductCommand, OrderCommand가 같은 값을 씁니다. |
| `NOTIFICATION_SERVICE_SUBJECT` | AI, Notification이 같은 값을 씁니다. |
| `ACCOUNT_WITHDRAWAL_SUBJECT` | 탈퇴 차단 호출 주체. Account, ProductCommand, OrderCommand, Payment가 같은 값을 씁니다. |
| `REDIS_HOST` | `terraform output redis`의 `primary_endpoint`. 장애 전환 뒤에도 같은 이름입니다. |
| `REDIS_PORT` | `6379` |
| `REDIS_SSL_ENABLED` | `true` (전송 암호화가 켜져 있어 TLS 없이는 접속되지 않습니다) |
| `REDIS_USERNAME` | `stockdrop-app` |
| `REDIS_PASSWORD` **S** | 16~128자, 공백·따옴표·@ 없이. 넣은 뒤 `scripts/redis-app-user.ps1`을 실행해야 Redis에 반영됩니다. |

Redis 값은 아직 Redis를 쓰는 서비스가 없어 앱 설정과 이름을 맞추는 단계가 남았습니다. Spring Boot 예시:

```yaml
spring:
  data:
    redis:
      host: ${REDIS_HOST}
      port: ${REDIS_PORT:6379}
      username: ${REDIS_USERNAME}
      password: ${REDIS_PASSWORD}
      ssl:
        enabled: ${REDIS_SSL_ENABLED:true}
      timeout: 2s
```

Redis는 캐시입니다. 재고·주문의 기준은 Command DB이며 Redis가 비어도 동작해야 합니다.

## 서비스별

모든 DB 서비스 공통: `DB_URL`, `DB_USERNAME`, `DB_PASSWORD` **S**

| 서비스 | DB_URL |
|---|---|
| account-service | `jdbc:postgresql://<RDS>:5432/stockdrop` |
| product-query-service | `jdbc:postgresql://<RDS>:5432/product_query` |
| order-query-service | `jdbc:postgresql://<RDS>:5432/orders_query` |
| payment-service | `jdbc:postgresql://<RDS>:5432/payment` |
| ai-service | `jdbc:postgresql://<RDS>:5432/ai_service` |
| notification-service | `jdbc:postgresql://<RDS>:5432/notification_service` |
| product-command-service | `jdbc:postgresql://command-db.stockdrop.internal:5432/product_command` |
| order-command-service | `jdbc:postgresql://command-db.stockdrop.internal:5432/order_command` |

DB 이름은 현재 로컬과 같게 맞췄습니다. 서비스마다 전용 계정을 만듭니다. 비밀번호는 입력 스크립트가 공통 값 하나를 받아 서비스 DB 8개와 Command DB 관리자·지표 계정에 넣습니다(20자 이상, 영문·숫자·`_.~-`만).

### account-service

| 이름 | 값 |
|---|---|
| `JWT_SIGNING_KEY_LOCATION` | `file:/run/secrets/stockdrop/account-signing.jwk` |
| `files/account-signing.jwk` **S** | 서명 키 JWK 파일의 base64. A/B Account가 같은 키를 써야 합니다. |
| `SELLER_DATA_ENCRYPTION_KEY` **S** | 판매자 계좌 등 암호화 키 |
| `ORDER_SERVICE_SECRET_HASH` **S** | Order 서비스 인증 비밀값의 BCrypt 해시 |
| `account.service-auth.clients.notification-service.subject` | shared `NOTIFICATION_SERVICE_SUBJECT`와 같은 값 |
| `account.service-auth.clients.notification-service.secret-hash` **S** | Notification `NOTIFICATION_CLIENT_SECRET`의 BCrypt 해시 |
| `account.service-auth.clients.notification-service.scopes` | `account.notifications.read,ai.personalization.read` |
| `MAIL_HOST`, `MAIL_USERNAME`, `MAIL_FROM` | 메일 발송 계정 |
| `MAIL_PASSWORD` **S** | 메일 앱 비밀번호 |
| `SELLER_CERTIFICATE_BUCKET` | `<버킷:seller-certificates>` |
| `ACCOUNT_SERVICE_AUTH_ENABLED` | `true` |
| `ACCOUNT_WITHDRAWAL_ENABLED` | `true` |
| `ACCOUNT_OUTBOX_PUBLISHER_ENABLED` | `true` |

### product-command-service

| 이름 | 값 |
|---|---|
| `PRODUCT_OUTBOX_PUBLISHER_ENABLED` | `true` |
| `PRODUCT_AI_CONSUMER_ENABLED` | `true` |
| `PRODUCT_IMAGES_ENABLED` | `true` |
| `PRODUCT_IMAGES_BUCKET` | `<버킷:product-images>` |
| `PRODUCT_IMAGES_REGION` | `ap-northeast-2` |

`*_IMAGES_LOCAL`, `*_IMAGES_ENDPOINT`(`AI_IMAGES_LOCAL` 포함)는 로컬 S3Mock용이라 운영에는 넣지 않습니다. 실수로 넣어도 `stockdrop-deploy`가 걸러 내고 이름만 로그에 남깁니다. 운영은 EC2 인스턴스 역할로 실제 S3에 접속하고, presigned URL도 실제 S3 주소(`https://<버킷>.s3.ap-northeast-2.amazonaws.com/...`)로 만들어집니다. 브라우저 업로드는 버킷 CORS(`browser_origins`)가 허용합니다.

### product-query-service

| 이름 | 값 |
|---|---|
| `QUERY_EVENTS_ENABLED` | `true` |
| `QUERY_IMAGES_ENABLED` | `true` |
| `QUERY_IMAGES_BUCKET` | `<버킷:product-images>` (product-command와 같은 버킷) |
| `QUERY_IMAGES_REGION` | `ap-northeast-2` |

### order-command-service

| 이름 | 값 |
|---|---|
| `ORDER_CHECKOUT_TERMS_VERSION` | `checkout-v1` |
| `ORDER_ACCOUNT_ENABLED`, `ORDER_PRODUCT_ENABLED` | `true` |
| `ORDER_PRODUCT_SERVICE_TOKEN` **S** | Product 내부 호출 토큰 |
| `ORDER_SERVICE_AUTH_ENABLED` | `true` |
| `ORDER_SERVICE_CLIENT_ID` | `order-command-service` |
| `ORDER_SERVICE_CLIENT_SECRET` **S** | Account의 `ORDER_SERVICE_SECRET_HASH`와 짝인 원문 비밀값 |
| `ORDER_OUTBOX_PUBLISHER_ENABLED` | `true` |
| `ORDER_PAYMENT_EVENTS_ENABLED` | `true` |
| `ORDER_IMAGES_ENABLED` | `true` |
| `ORDER_IMAGES_BUCKET` | `<버킷:inquiry-images>` |

현재 서버는 `ORDER_PAYMENT_ENABLED=false`입니다. Kafka 결제 이벤트 방식만 쓰는 상태라면 운영도 넣지 않습니다.

### order-query-service

| 이름 | 값 |
|---|---|
| `ORDER_QUERY_EVENTS_ENABLED` | `true` |

### payment-service

| 이름 | 값 |
|---|---|
| `TOSS_CLIENT_KEY` | 토스 클라이언트 키 (공개 가능) |
| `TOSS_SECRET_KEY` **S** | 토스 시크릿 키 |
| `PAYMENT_TOSS_ENABLED`, `PAYMENT_MESSAGING_ENABLED`, `PAYMENT_PROCESSING_ENABLED`, `PAYMENT_OUTBOX_PUBLISHER_ENABLED` | `true` |

### ai-service

| 이름 | 값 |
|---|---|
| `OPENAI_API_KEY` **S** | OpenAI 키 |
| `OPENAI_VISION_MODEL` | 현재 서버와 같은 모델 이름 |
| `AI_CONSUMER_ENABLED`, `AI_WORKER_ENABLED`, `AI_OUTBOX_PUBLISHER_ENABLED`, `AI_VISION_ENABLED` | `true` |
| `PRODUCT_IMAGES_BUCKET` | `<버킷:product-images>` |
| `PRODUCT_IMAGES_REGION` | `ap-northeast-2` |

GA 추천(`AI_GA_ENABLED`, `GA_BIGQUERY_*`)과 개인화(`AI_PERSONALIZATION_ENABLED`)는 현재 서버에서도 꺼져 있습니다.

### notification-service

| 이름 | 값 |
|---|---|
| `NOTIFICATION_CLIENT_SECRET` **S** | 알림 서비스 인증 비밀값 |
| `VAPID_PUBLIC_KEY`, `VAPID_SUBJECT` | 웹 푸시 공개키와 연락처 |
| `VAPID_PRIVATE_KEY` **S** | 웹 푸시 개인키 |
| `PUSH_ENCRYPTION_KEY` **S** | 구독 정보 암호화 키 |
| `WEB_PUSH_ENABLED`, `NOTIFICATION_CONSUMER_ENABLED`, `NOTIFICATION_BUSINESS_CONSUMER_ENABLED`, `NOTIFICATION_PRODUCT_ALERT_ENABLED`, `NOTIFICATION_WORKER_ENABLED` | `true` |

### 회원제 (시연 목적, 테스트 키만)

월 구독 회원제 코드는 모든 플래그가 기본 false라 아래 값이 없어도 기존 기능에 영향이 없습니다. 운영 배포 승인 뒤 사용자가 직접 넣습니다. 비밀값은 화면, 명령 인자, PR, 채팅에 남기지 않고 Console의 Parameter Store 화면에서 SecureString으로 입력합니다. 로컬 `.env`의 키를 재사용하지 않고 운영 전용 새 값을 만듭니다. `put-parameters.ps1`에는 아직 넣지 않았습니다.

| 경로 | 값 |
|---|---|
| `payment-service/TOSS_BILLING_CLIENT_KEY` | 토스 API 개별 연동 클라이언트 키(자동결제 MID). 위젯 키 `TOSS_CLIENT_KEY`와 다릅니다. |
| `payment-service/TOSS_BILLING_SECRET_KEY` **S** | 같은 MID의 API 개별 연동 시크릿 키. 현재 코드는 test_ 키만 허용합니다. |
| `payment-service/MEMBERSHIP_BILLING_DATA_KEY_V1` **S** | 빌링키 암호화용 32바이트 AES 키의 base64. 판매자, 푸시 키와 다른 새 값입니다. 바꾸면 기존 빌링키를 복호화하지 못합니다. |
| `payment-service/MEMBERSHIP_BILLING_ENABLED` | `false`. 빌링 통신 활성화 |
| `payment-service/MEMBERSHIP_API_ENABLED` | `false`. 신규 가입 API |
| `payment-service/MEMBERSHIP_RENEWAL_ENABLED` | `false`. 정기 청구 생성 |
| `payment-service/MEMBERSHIP_RECOVERY_ENABLED` | `false`. 발급, 청구, 조회, 키 삭제 작업 실행. 가입을 막아도 UNKNOWN 복구를 위해 따로 켭니다. |
| `payment-service/MEMBERSHIP_CONSUMER_ENABLED` | `false`. 해지 명령 소비 |
| `account-service/MEMBERSHIP_CONSUMER_ENABLED` | `false`. 결과 projection 소비와 만료 예정 알림 |
| `account-service/MEMBERSHIP_API_ENABLED` | `false`. 해지 요청 API |
| `account-service/MEMBERSHIP_WITHDRAWAL_CHECK_ENABLED` | `false`. 탈퇴 때 Payment 회원제 차단과 종료. Payment 가입 API를 켜기 전에 true여야 합니다. |
| `notification-service/NOTIFICATION_MEMBERSHIP_CONSUMER_ENABLED` | `false`. 회원제 알림 소비 |
| `order-command-service/MEMBERSHIP_SHIPPING_ENABLED` | `false`. 회원 배송비 할인. 마지막에 켭니다. |

금액과 약관 버전(`MEMBERSHIP_AMOUNT`, `MEMBERSHIP_PLAN_VERSION`, `MEMBERSHIP_TERMS_VERSION`)은 코드 기본값(4900원, `monthly-v1`, `recurring-v1`)을 유지합니다. redirect는 기존 Vercel 주소가 기본값입니다. Payment는 같은 경로의 `https://stockdrop.cloud`도 허용하며 멤버십 성공과 실패 호스트가 다르면 기동하지 않습니다.

### 프론트 도메인 전환

아래 경로는 모두 `/stockdrop/prod/` 아래의 `String`입니다. 도메인 연결 전에는 공통 Origin만 두 주소로 허용하고, 네 귀환 주소는 미설정 상태로 기존 Vercel 기본값을 유지합니다. `put-parameters.ps1`은 귀환 주소를 자동으로 넣거나 바꾸지 않습니다.

| 경로 | 전환 때 넣을 값 |
|---|---|
| `shared/APP_ALLOWED_ORIGINS` | `https://stockdrop-app.vercel.app,https://stockdrop.cloud` |
| `payment-service/PAYMENT_ADVERTISING_SUCCESS_URL` | `https://stockdrop.cloud/#/seller/advertising/toss/success` |
| `payment-service/PAYMENT_ADVERTISING_FAIL_URL` | `https://stockdrop.cloud/#/seller/advertising/toss/fail` |
| `payment-service/MEMBERSHIP_SUCCESS_URL` | `https://stockdrop.cloud/#/membership/billing/success` |
| `payment-service/MEMBERSHIP_FAIL_URL` | `https://stockdrop.cloud/#/membership/billing/fail` |

`stockdrop-deploy`는 shared와 서비스별 SSM 경로를 읽어 env 파일을 만들고 Compose의 `env_file`로 전달합니다. 새 광고 변수도 별도 허용 목록 없이 전달됩니다. 서비스별 `APP_ALLOWED_ORIGINS`가 있으면 shared보다 우선하므로 두 주소를 모두 넣어야 합니다.

순서: 두 Origin을 허용하고 Account, Gateway, PurchaseGateway에 반영 → 이미지 버킷의 `browser_origins`에도 두 주소 허용 → Vercel 도메인 연결과 HTTPS, 로그인, CSRF, 이미지 업로드 확인 → Payment의 네 귀환 주소를 함께 전환하고 컨테이너 재생성 → 광고 결제와 멤버십 귀환 확인. 기존 주소는 계속 허용합니다. 실제 `terraform.tfvars`가 `browser_origins`를 덮어쓰면 기본값 추가만으로 버킷 CORS가 바뀌지 않으므로 적용 담당자가 기존 목록에 새 주소를 더해야 합니다. 이번 변경에서는 DNS, SSM, 버킷과 운영 컨테이너를 변경하지 않습니다.

되돌릴 때는 네 귀환 주소의 호스트를 모두 `stockdrop-app.vercel.app`으로 바꾸거나 네 변수를 제거하고 Payment 컨테이너를 재생성합니다. Origin과 버킷 CORS의 두 주소 허용은 유지합니다. 각 귀환 경로와 fragment는 그대로 둡니다.

전제: 시연 목적으로 테스트 키(test_)만 허용해 운영에서 켭니다. 현재 Payment 코드는 test_ 빌링 키만 허용하며 테스트 키 결제는 실제로 청구되지 않습니다. 켜기 전에 `TOSS_BILLING_SECRET_KEY`가 test_로 시작하는지 값을 출력하지 않고 확인합니다. 실결제는 계약과 live 키 지원 코드 변경, 별도 승인 뒤에 합니다.

켜는 순서: 토픽 생성(`hosts/kafka/topics.sh`) → Notification 소비 → Account 소비와 탈퇴 연계 → Payment 소비와 복구 → Payment 갱신 → Payment 빌링과 가입 API → Account 해지 API → Order 배송비 할인. 끌 때는 가입 API와 할인부터 끄고 복구는 UNKNOWN이 남지 않을 때까지 유지합니다.

### gateway, purchase-gateway, eureka

shared 값만 사용합니다. 서비스별로 넣을 값이 없습니다.

## S3 버킷

`modules/s3`가 만드는 비공개 버킷 3개입니다. 서비스 EC2 역할(app)이 이 버킷만 읽고 쓸 수 있습니다.

| 버킷 | 쓰는 서비스 | 브라우저 CORS |
|---|---|---|
| `seller-certificates` | account-service | 없음 (서버만 접근) |
| `product-images` | product-command, product-query, ai | `browser_origins`에서 PUT, GET, HEAD |
| `inquiry-images` | order-command | `browser_origins`에서 PUT, GET, HEAD |

- 브라우저는 서비스가 발급한 presigned URL로만 올리고 받습니다. 공개 읽기는 없습니다.
- 임시 업로드 경로(`product-uploads/`, `order-inquiry-uploads/`)는 2일 뒤 자동 삭제됩니다.
- 버전 관리가 켜져 있어 지우거나 덮어쓴 파일은 30일 동안 이전 버전으로 남습니다.

## 단일 EC2 (hosts/deploy.ps1)

서버가 직접 읽습니다. 모두 SecureString이며 `openssl rand -hex 32`처럼 영문·숫자로 만듭니다(Command DB 값은 20자 이상, 영문·숫자·`_.~-`만).

| 경로 | 쓰는 곳 |
|---|---|
| `/stockdrop/prod/command-db/ADMIN_PASSWORD` | Command DB 관리자(`command_admin`). 최초 초기화 때만 적용됩니다. |
| `/stockdrop/prod/command-db/METRICS_PASSWORD` | DB 지표 수집 전용 계정(`metrics`, `pg_monitor` 권한만) |
| `/stockdrop/prod/product-command-service/DB_PASSWORD` | 서비스와 같은 값. Command DB의 `product` 계정 비밀번호가 됩니다. |
| `/stockdrop/prod/order-command-service/DB_PASSWORD` | 서비스와 같은 값. Command DB의 `orders` 계정 비밀번호가 됩니다. |
| `/stockdrop/prod/shared/MONITORING_SCRAPE_TOKEN` | 서비스와 같은 값. Prometheus의 `secrets/scrape-token`이 됩니다. |
| `/stockdrop/prod/monitoring/GRAFANA_PASSWORD` | Grafana `admin` 비밀번호(12자 이상) |

Command DB의 `DB_USERNAME`은 product-command-service가 `product`, order-command-service가 `orders`입니다.

## 풀 및 메모리 변수

`general_services`는 core 네 서비스, `query_services`는 query 네 서비스입니다. Eureka memory_mb=384, AI memory_mb=768이며 나머지 상한은 README 표를 따릅니다. `query_instance_type=t4g.medium`, `query_min_size=2`, `query_max_size=3`, `purchase_instance_type=t4g.medium`입니다. `pool_health_check_type`은 general/purchase에 적용되며 query는 EC2로 고정합니다.

서비스 SSM 경로와 release 경로는 이동 전후 동일합니다. eureka_hosts를 공유하고 query의 eureka_enis는 빈 목록입니다. `ACCOUNT_JWKS_URI`나 Eureka 주소가 localhost 또는 이전 인스턴스 IP를 가리키는 override는 이동 전에 비밀값을 출력하지 않는 검사로 확인합니다. 메모리 변경은 user_data와 LT 버전을 바꾸지만 기존 컨테이너 상한을 바꾸지는 않습니다. general의 automatic_instance_refresh=false이므로 별도 승인한 유지보수가 필요합니다.

쿠폰 단계 파라미터 이름과 기본 false 및 배포 순서는 [coupon-rollout.md](coupon-rollout.md)를 따릅니다.

## Monitoring Slack 선택 값

`/stockdrop/prod/monitoring/SLACK_WEBHOOK_URL`은 선택적인 `SecureString`입니다. 사용자 지정 `ParameterPath`이면 그 접두사 아래 `monitoring/SLACK_WEBHOOK_URL`을 사용합니다. Slack Incoming Webhook URL만 허용하고 값은 출력하지 않습니다. 기존 `/monitoring/*` IAM 읽기 권한을 사용합니다.

승인된 비밀값 입력 절차로 파라미터를 저장하면 켜고 삭제하면 끕니다. 빈 값이나 잘못된 값은 끄는 방법이 아니며 실행을 실패시킵니다. 권한 오류 등 다른 SSM 오류도 실패합니다. 저장 또는 삭제 후 [운영 절차](operations.md#monitoring-slack)의 배포 명령으로 적용합니다. Infra의 start.sh는 서버에 복사되는 파일이므로 변경 시 `hosts/deploy.ps1 -Role monitoring`으로 다시 올려야 합니다.
