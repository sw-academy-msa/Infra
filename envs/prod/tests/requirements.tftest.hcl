# 설계 요구사항 검사입니다. AWS에 접속하지 않도록 mock provider로 plan만 만듭니다.
# 실행: cd envs/prod; terraform init -backend=false; terraform test
mock_provider "aws" {
  # 계정 ID와 AMI처럼 형식이 정해진 값만 흉내 냅니다.
  mock_data "aws_caller_identity" {
    defaults = { account_id = "000000000000" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2", name = "ap-northeast-2" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-00000000000000000" }
  }
  mock_data "aws_subnet" {
    defaults = { availability_zone = "ap-northeast-2a" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::000000000000:role/mock" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-northeast-2:000000000000:loadbalancer/app/mock/0", arn_suffix = "app/mock/0" }
  }
  mock_resource "aws_acm_certificate" {
    defaults = { arn = "arn:aws:acm:ap-northeast-2:000000000000:certificate/mock", domain_validation_options = [] }
  }
  mock_resource "aws_db_instance" {
    defaults = { master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ap-northeast-2:000000000000:secret:mock", kms_key_id = "", secret_status = "active" }] }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:ap-northeast-2:000000000000:log-group:mock" }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:ap-northeast-2:000000000000:function:mock" }
  }
}

variables {
  domain_name = "example.com"
}

run "plan" {
  command = plan

  # 운영 알람 28개 중 루트의 27개를 검사합니다. EC2 recover는 OK 동작에서 제외합니다.
  override_resource {
    override_during = plan
    target          = aws_sns_topic.alerts
    values          = { arn = "arn:aws:sns:ap-northeast-2:000000000000:test-alerts" }
  }
  assert {
    condition = (
      length(concat(
        values(aws_cloudwatch_metric_alarm.system_check),
        values(aws_cloudwatch_metric_alarm.instance_check),
        values(aws_cloudwatch_metric_alarm.cpu),
        values(aws_cloudwatch_metric_alarm.cpu_credit),
        [aws_cloudwatch_metric_alarm.alb_5xx],
        values(aws_cloudwatch_metric_alarm.target_5xx),
        values(aws_cloudwatch_metric_alarm.target_latency),
        values(aws_cloudwatch_metric_alarm.healthy_hosts),
        values(aws_cloudwatch_metric_alarm.rds)
      )) == 27 &&
      alltrue([for alarm in concat(
        values(aws_cloudwatch_metric_alarm.system_check),
        values(aws_cloudwatch_metric_alarm.instance_check),
        values(aws_cloudwatch_metric_alarm.cpu),
        values(aws_cloudwatch_metric_alarm.cpu_credit),
        [aws_cloudwatch_metric_alarm.alb_5xx],
        values(aws_cloudwatch_metric_alarm.target_5xx),
        values(aws_cloudwatch_metric_alarm.target_latency),
        values(aws_cloudwatch_metric_alarm.healthy_hosts),
        values(aws_cloudwatch_metric_alarm.rds)
      ) : alarm.ok_actions == toset([aws_sns_topic.alerts.arn])])
    )
    error_message = "운영 루트 알람 27개의 ok_actions는 공통 SNS 주제만 가져야 합니다."
  }

  # 기본 정상 운영 EC2는 9대입니다: core(general) 2 + query 2 + 구매 2 + Kafka·Command DB·모니터링 3. (NAT 인스턴스는 별도)
  assert {
    condition     = module.general_pool.asg_name != "" && length(module.host) == 3
    error_message = "고정 역할 EC2는 Kafka·Command DB·모니터링 3대여야 합니다."
  }
  assert {
    condition     = var.general_min_size == 2 && var.query_min_size == 2 && var.purchase_min_size == 2
    error_message = "core·query·구매 풀 기본 대수는 각각 2대여야 합니다."
  }
  assert {
    condition     = var.general_instance_type == "t4g.medium" && var.purchase_instance_type == "t4g.medium"
    error_message = "core(general) 풀과 구매 풀은 t4g.medium이어야 합니다."
  }
  assert {
    condition     = var.host_instance_types["kafka"] == "t4g.small" && var.host_instance_types["monitoring"] == "t4g.small"
    error_message = "Kafka·모니터링 EC2는 t4g.small이어야 합니다."
  }
  # core 풀 서비스 5개, query 풀 서비스 4개, 구매 풀 서비스 3개입니다.
  assert {
    condition     = length(var.general_services) == 5 && length(var.query_services) == 4 && length(var.purchase_services) == 3
    error_message = "core 5개와 query 4개, 구매 풀 컨테이너 3개여야 합니다."
  }
  assert {
    condition     = module.query_pool.asg_name != "" && var.query_instance_type == "t4g.medium"
    error_message = "query 풀은 t4g.medium이어야 합니다."
  }
  assert {
    condition     = one([for s in var.general_services : s.memory_mb if s.name == "eureka"]) == 512 && one([for s in var.query_services : s.memory_mb if s.name == "ai-service"]) == 768
    error_message = "Eureka 메모리 상한은 512MB, AI는 768MB여야 합니다."
  }
  assert {
    condition     = one([for s in var.general_services : s.memory_mb if s.name == "coupon-service"]) == 768 && one([for s in var.general_services : s.port if s.name == "coupon-service"]) == 8088
    error_message = "CouponService는 general 풀에서 8088 포트와 768MB를 사용해야 합니다."
  }
  assert {
    condition     = local.deploy_targets.CouponService.pool == "general" && local.deploy_targets.CouponService.repo_id == 1471015554 && contains(local.services, "coupon-service")
    error_message = "쿠폰 ECR과 CD 역할은 확인한 레포 ID 및 general 풀에 연결해야 합니다."
  }
  # 컨테이너 호스트 포트가 풀 안에서 겹치지 않아야 Eureka 등록 포트와 실제 포트가 같게 유지됩니다.
  assert {
    condition = (
      length(distinct([for s in var.general_services : s.port])) == length(var.general_services) &&
      length(distinct([for s in var.purchase_services : s.port])) == length(var.purchase_services)
    )
    error_message = "풀 안의 서비스 호스트 포트가 겹칩니다."
  }
  # 비용 때문에 RDS는 Single-AZ, Redis는 끈 상태로 시작합니다(2026-11 결정). 바꾸면 이 조건도 함께 바꿉니다.
  assert {
    condition     = !var.rds_multi_az && !var.enable_redis
    error_message = "기본값은 RDS Single-AZ, Redis 끔입니다."
  }
  assert {
    condition     = length(local.eureka_nodes) == 2
    error_message = "Eureka 고정 주소는 AZ마다 하나씩 2개여야 합니다."
  }
  # 고정 역할 EC2는 AZ1 app 서브넷에 둡니다(데이터 서브넷은 인터넷 경로가 없음).
  assert {
    condition     = alltrue([for k, h in local.hosts : startswith(h.ip, "10.20.10.")])
    error_message = "Kafka·Command DB·모니터링은 AZ1 app 서브넷(10.20.10.0/24)에 있어야 합니다."
  }
  assert {
    condition     = length(setintersection(toset(local.eureka_ips), toset([for h in local.hosts : h.ip]))) == 0
    error_message = "Eureka 고정 IP와 고정 역할 EC2 IP가 겹칩니다."
  }
}

run "data_subnet_is_isolated" {
  # mock provider의 apply는 AWS를 부르지 않고 가짜 ID만 만듭니다.
  command = apply

  module {
    source = "../../modules/network"
  }
  variables {
    name     = "test"
    vpc_cidr = "10.20.0.0/16"
    azs      = ["ap-northeast-2a", "ap-northeast-2c"]
  }

  assert {
    condition     = aws_route_table_association.data[0].route_table_id == aws_route_table.data.id
    error_message = "data 서브넷은 인터넷 경로가 없는 전용 라우팅 테이블을 써야 합니다."
  }
  assert {
    condition     = aws_route.private_nat.route_table_id != aws_route_table.data.id
    error_message = "NAT 기본 경로가 data 라우팅 테이블에 들어가면 안 됩니다."
  }
  assert {
    condition     = [for s in aws_subnet.data : s.cidr_block] == ["10.20.20.0/24", "10.20.21.0/24"]
    error_message = "data 서브넷 CIDR이 설계와 다릅니다."
  }
  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "공개 서브넷도 자동 공인 IP를 주지 않아야 합니다(ALB·NAT만 둡니다)."
  }
  # NAT 인스턴스도 다른 EC2와 같은 기준: SSM 관리, IMDSv2, 암호화된 gp3 루트 디스크.
  assert {
    condition = (
      aws_instance.nat.iam_instance_profile == aws_iam_instance_profile.nat.name &&
      aws_instance.nat.metadata_options[0].http_tokens == "required" &&
      aws_instance.nat.root_block_device[0].encrypted &&
      aws_instance.nat.root_block_device[0].volume_type == "gp3"
    )
    error_message = "NAT 인스턴스는 SSM 역할, IMDSv2, 암호화 gp3 루트 디스크를 써야 합니다."
  }
}

run "redis_is_multi_az_with_tls" {
  command = apply

  module {
    source = "../../modules/redis"
  }
  variables {
    name              = "test"
    subnet_ids        = ["subnet-a", "subnet-c"]
    azs               = ["ap-northeast-2a", "ap-northeast-2c"]
    security_group_id = "sg-0"
  }

  assert {
    condition = (
      aws_elasticache_replication_group.this.num_cache_clusters == 2 &&
      aws_elasticache_replication_group.this.multi_az_enabled &&
      aws_elasticache_replication_group.this.automatic_failover_enabled &&
      aws_elasticache_replication_group.this.transit_encryption_enabled
    )
    error_message = "Redis는 Primary+Replica, Multi-AZ, 자동 장애 전환, TLS여야 합니다."
  }
  assert {
    condition     = aws_elasticache_user.default.access_string == "off -@all"
    error_message = "default 사용자는 꺼져 있어야 합니다."
  }
}

run "kafka_restart_recovery_notification" {
  command = plan
  module {
    source = "../../modules/kafka_restart"
  }
  variables {
    name            = "test"
    instance_id     = "i-00000000000000000"
    alarm_topic_arn = "arn:aws:sns:ap-northeast-2:000000000000:test-alerts"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.errors.ok_actions == toset([var.alarm_topic_arn])
    error_message = "운영 알람 28번째인 Kafka 재기동 Lambda 알람도 SNS 주제만 복구 대상으로 가져야 합니다."
  }
}

run "redis_recovery_notifications" {
  command = plan
  variables {
    enable_redis = true
  }
  override_resource {
    override_during = plan
    target          = aws_sns_topic.alerts
    values          = { arn = "arn:aws:sns:ap-northeast-2:000000000000:test-alerts" }
  }
  assert {
    condition = (
      length(aws_cloudwatch_metric_alarm.redis) == 6 &&
      length(aws_cloudwatch_metric_alarm.redis_replication_lag) == 1 &&
      alltrue([for alarm in concat(
        values(aws_cloudwatch_metric_alarm.redis),
        aws_cloudwatch_metric_alarm.redis_replication_lag
      ) : alarm.ok_actions == toset([aws_sns_topic.alerts.arn])])
    )
    error_message = "Redis를 켜면 추가 알람 7개의 ok_actions도 공통 SNS 주제만 가져야 합니다."
  }
}
