{pkgs, ...}: {
  # ../../ in a comment is allowed
  environment.systemPackages = [pkgs.hello];
  nodePath = "../../node_modules/pkg";
}
