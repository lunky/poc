# A zone for just the app's own name. It lives here rather than in infra/app so its name servers, and so
# the delegation below, survive infra/app being destroyed and recreated.
resource "aws_route53_zone" "app" {
  name    = var.domain_name
  comment = "${var.project}: delegated from ${var.parent_domain}"
}

data "aws_route53_zone" "parent" {
  provider = aws.parent_dns
  name     = var.parent_domain
}

# The only change made to the parent domain. The pipeline has no access to that account.
resource "aws_route53_record" "delegation" {
  provider = aws.parent_dns
  zone_id  = data.aws_route53_zone.parent.zone_id
  name     = var.domain_name
  type     = "NS"
  ttl      = 300
  records  = aws_route53_zone.app.name_servers
}
