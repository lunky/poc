# Lives here rather than in infra/app so the first image can be pushed before the ECS service exists.
resource "aws_ecr_repository" "app" {
  name = var.project

  # POC shortcut: tags are mutable so a deploy of the same commit can simply be re-run.
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}
