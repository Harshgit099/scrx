# Adds the screen-broadcast extension to the Xcode project made by `flutter create`.
require 'xcodeproj'

ios_dir, app_id = ARGV
project = Xcodeproj::Project.open(File.join(ios_dir, 'Runner.xcodeproj'))
runner = project.targets.find { |t| t.name == 'Runner' } or abort 'Runner target not found'
abort 'Broadcast target already exists' if project.targets.any? { |t| t.name == 'Broadcast' }

ext = project.new_target(:app_extension, 'Broadcast', :ios, '15.0')
group = project.main_group.new_group('Broadcast', 'Broadcast')
ext.add_file_references(%w[SampleHandler.swift Compositor.swift].map { |f| group.new_reference(f) })
group.new_reference('Info.plist')

ext.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => "#{app_id}.Broadcast",
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'INFOPLIST_FILE' => 'Broadcast/Info.plist',
    'CODE_SIGN_ENTITLEMENTS' => 'Broadcast/Broadcast.entitlements',
    'CODE_SIGN_STYLE' => 'Automatic',
    'SWIFT_VERSION' => '5.0',
    'IPHONEOS_DEPLOYMENT_TARGET' => '15.0',
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'SKIP_INSTALL' => 'YES'
  )
end
runner.build_configurations.each do |config|
  config.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
end

package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
package.repositoryURL = 'https://github.com/HaishinKit/HaishinKit.swift'
package.requirement = { 'kind' => 'exactVersion', 'version' => '2.3.3' }
project.root_object.package_references << package

%w[HaishinKit RTMPHaishinKit].each do |name|
  product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  product.package = package
  product.product_name = name
  ext.package_product_dependencies << product
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = product
  ext.frameworks_build_phase.files << build_file
end

runner.add_dependency(ext)
embed = runner.new_copy_files_build_phase('Embed Broadcast Extension')
embed.symbol_dst_subfolder_spec = :plug_ins
embed.add_file_reference(ext.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
# Must run before Flutter's "Thin Binary" script, or Xcode reports a dependency cycle.
thin = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
runner.build_phases.move(embed, thin) if thin

project.save
puts 'Added Broadcast extension'
